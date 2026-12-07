// reFrozen: Warcraft III: The Frozen Throne 1.26a, recompiled.
//
//   refrozen [--game <install dir>] [game arguments...]
//
// The install dir is the player's own 1.26a install (scripts/native_install.py);
// it defaults to REFROZEN_GAME_DIR, then to the repository's game/native-install.
// war3.exe is the process image; the DLLs it and game.dll use are lifted with
// it and listed below in load-dependency order (an importer after what it
// imports), which is also the order they are mapped in.

#include <cctype>
#include <cstdio>
#include <cstdlib>
#include <filesystem>
#include <string>
#include <system_error>

#include "runtime/runtime.h"

#ifdef REFROZEN_DYNAMIC_MODULE
#include <dlfcn.h>

#include <fstream>
#endif

namespace {

constexpr const char* kGuestDir = "C:\\Program Files\\Warcraft III";
constexpr const char* kWar3Key = "Software\\Blizzard Entertainment\\Warcraft III";
constexpr const char* kExeName = "war3.exe";

// The install comes from a Windows machine, where names are case-insensitive
// and "War3.exe"/"War3.mpq" are spelled however the release felt like it.
// Linux filesystems are case-sensitive, and the macOS default is only
// case-insensitive, not case-preserving-neutral either (an install moved to a
// case-sensitive APFS volume behaves like Linux). So resolve the install path
// and the process image inside it the way Windows would - the runtime already
// does this for guest paths (hle::HostPath), this is the launcher's half.
bool SameName(const std::string& a, const std::string& b) {
  if (a.size() != b.size()) return false;
  for (size_t i = 0; i < a.size(); i++) {
    const auto ca = static_cast<unsigned char>(a[i]);
    const auto cb = static_cast<unsigned char>(b[i]);
    if (std::tolower(ca) != std::tolower(cb)) return false;
  }
  return true;
}

// `dir/name` if it exists, else the entry of `dir` that matches ignoring
// case, else `dir/name` so the caller can report it.
std::filesystem::path ResolveIn(const std::filesystem::path& dir, const std::string& name) {
  std::error_code ec;
  const std::filesystem::path exact = dir / name;
  if (std::filesystem::exists(exact, ec)) return exact;
  std::filesystem::directory_iterator it(dir, ec);
  const std::filesystem::directory_iterator end;
  for (; !ec && it != end; it.increment(ec)) {
    if (SameName(it->path().filename().string(), name)) return it->path();
  }
  return exact;
}

// Resolve every component of a path, so that a directory typed with the wrong
// case (".../warcraft iii" for ".../Warcraft III") still works.
std::filesystem::path ResolvePath(const std::filesystem::path& p) {
  std::filesystem::path out = p.is_absolute() ? p.root_path() : std::filesystem::path(".");
  for (const auto& part : p.relative_path()) {
    const std::string name = part.string();
    if (name == ".") continue;
    if (name == "..") {
      out /= part;
      continue;
    }
    out = ResolveIn(out, name);
  }
  return out;
}

recomp::GameConfig Config(const std::string& exe_name) {
  recomp::GameConfig g;
  g.id = "refrozen";
  g.guest_dir = kGuestDir;
  g.exe_name = exe_name;
  // What the RoC and TFT installers write (InstallerFileList.xml <registry_key>,
  // values observed in the official install under Wine).
  const std::string dir = std::string(kGuestDir) + "\\";
  for (const char* root : {"HKLM\\", "HKCU\\"}) {
    g.registry.push_back({std::string(root) + kWar3Key, "InstallPath", dir});
    g.registry.push_back({std::string(root) + kWar3Key, "GamePath", dir + "Frozen Throne.exe"});
  }
  g.registry.push_back({std::string("HKCU\\") + kWar3Key, "Program", dir + "Warcraft III.exe"});
  // Settings game.dll keeps as DWORDs. seenintromovie: the intro has been
  // seen, so it is not played (it needs DirectShow, blizzard.ax). Gfx
  // OpenGL: the game's own OpenGL renderer instead of Direct3D 8.
  g.registry_dwords.push_back({std::string("HKCU\\") + kWar3Key + "\\Misc", "seenintromovie", 1});
  g.registry_dwords.push_back({std::string("HKCU\\") + kWar3Key, "Gfx OpenGL", 1});
  g.lifted_dlls = {
      {"msvcr80.dll"},  // imported by war3.exe, game.dll, Storm.dll
      {"Storm.dll"},    // imported by war3.exe and game.dll (by ordinal)
      {"Mss32.dll"},    // imported by war3.exe and game.dll
      {"ijl15.dll"},    // Intel JPEG Library, imported by game.dll (by ordinal)
      {"game.dll"},     // LoadLibrary'd by war3.exe
      {"redist\\miles\\Mp3dec.asi"},  // Miles providers, LoadLibrary'd by Mss32
      {"redist\\miles\\Mssfast.m3d"},
      {"redist\\miles\\Msseax2.m3d"},
      {"redist\\miles\\Mssdolby.m3d"},
      {"redist\\miles\\Reverb3.flt"},
  };
  return g;
}

#ifdef REFROZEN_DYNAMIC_MODULE
// The game module: the player's own game code, lifted and compiled on this
// Mac by the first-run builder (scripts/poc/build_module.sh). Its function
// table registers itself when it is loaded. It must come from the same
// reFrozen build as this launcher: its stamp file is checked before any of
// its code runs, and its stamp symbol after loading.
bool LoadGameModule(const std::string& path) {
  const std::filesystem::path dir = std::filesystem::path(path).parent_path();
  std::string stamp;
  std::ifstream(dir / "stamp.txt") >> stamp;
  if (stamp != REFROZEN_MODULE_STAMP) {
    std::fprintf(stderr, "refrozen: the game module %s is %s, this reFrozen needs %s: "
                         "rebuild it\n", path.c_str(), stamp.empty() ? "missing or unstamped"
                         : ("from build " + stamp).c_str(), REFROZEN_MODULE_STAMP);
    return false;
  }
  void* module = dlopen(path.c_str(), RTLD_NOW | RTLD_LOCAL);
  if (!module) {
    std::fprintf(stderr, "refrozen: cannot load the game module: %s\n", dlerror());
    return false;
  }
  const auto* symbol = static_cast<const char* const*>(dlsym(module, "refrozen_module_stamp"));
  if (!symbol || std::string(*symbol) != REFROZEN_MODULE_STAMP) {
    std::fprintf(stderr, "refrozen: the game module %s does not match its stamp file: "
                         "rebuild it\n", path.c_str());
    return false;
  }
  return true;
}

std::string DataFolder() {
  const char* home = std::getenv("HOME");
  const std::string base = home ? home : "";
#if defined(__APPLE__)
  return base + "/Library/Application Support/reFrozen";
#else
  const char* xdg = std::getenv("XDG_DATA_HOME");
  return (xdg && *xdg ? std::string(xdg) : base + "/.local/share") + "/reFrozen";
#endif
}

std::string DefaultModule() {
#if defined(__APPLE__)
  return DataFolder() + "/build/current/war3.dylib";
#else
  return DataFolder() + "/build/current/war3.so";
#endif
}
#endif

}  // namespace

int main(int argc, char** argv) {
  const char* env = std::getenv("REFROZEN_GAME_DIR");
#ifdef REFROZEN_DYNAMIC_MODULE
  std::string game_dir = env ? env : DataFolder() + "/game";
#else
  std::string game_dir = env ? env : REFROZEN_DEFAULT_GAME_DIR;
#endif
  std::string args;
#ifdef REFROZEN_DYNAMIC_MODULE
  const char* module_env = std::getenv("REFROZEN_MODULE");
  std::string module = module_env ? module_env : DefaultModule();
#endif
  for (int i = 1; i < argc; i++) {
    std::string a = argv[i];
    if (a == "--game" && i + 1 < argc) {
      game_dir = argv[++i];
      continue;
    }
#ifdef REFROZEN_DYNAMIC_MODULE
    if (a == "--module" && i + 1 < argc) {
      module = argv[++i];
      continue;
    }
#endif
    args += (args.empty() ? "" : " ") + a;
  }
  const std::filesystem::path dir = ResolvePath(game_dir);
  const std::filesystem::path exe = ResolveIn(dir, kExeName);
  if (!std::filesystem::is_directory(dir)) {
    std::fprintf(stderr, "refrozen: %s is not a directory\n", game_dir.c_str());
    return 2;
  }
  if (!std::filesystem::is_regular_file(exe)) {
    std::fprintf(stderr, "refrozen: no %s in %s (install with scripts/native_install.py, "
                         "or pass --game <install dir>)\n", kExeName, dir.c_str());
    return 2;
  }
#ifdef REFROZEN_DYNAMIC_MODULE
  if (!LoadGameModule(module)) return 3;
#endif
  // The guest sees the name the file actually has, as on Windows.
  return recomp::RunProcess(Config(exe.filename().string()), exe.string(), dir.string(), args);
}
