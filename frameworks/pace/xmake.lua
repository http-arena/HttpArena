set_project("pace-arena")
set_languages("c11", "cxx20")
add_rules("mode.release")
set_optimize("fastest")
add_cxflags("-march=native", "-flto=thin", "-fno-semantic-interposition", {force = true})
add_ldflags("-flto=thin", "-fuse-ld=lld", "-Wl,--thinlto-jobs=" .. (os.getenv("JOBS") or "4"), {force = true})
local profile = os.getenv("ARENA_PROFILE_FLAG")
if profile and #profile > 0 then
    add_cxflags(profile, {force = true})
    add_ldflags(profile, {force = true})
end
add_includedirs("/opt/aws/include", "pace/src")
add_linkdirs("/opt/aws/lib")
-- Use PACE's published module definitions with AWS-LC and Debian liburing.
includes("pace/xmake/options.lua")
includes("pace/xmake/targets.lua")

target("arena")
    set_strip("none")
    set_kind("binary")
    add_deps("pace")
    add_files("*.cpp", "benchmark.pb.cc", "yyjson.c")
    add_syslinks("mimalloc", "crypto", "dl", "m", "uring", "protobuf-lite", "isal")
