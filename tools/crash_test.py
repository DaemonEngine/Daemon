#!/usr/bin/env python3
"""Breakpad crash test script

Do an end-to-end test of the Breakpad crash dump and stack trace workflow:
- Generate symbols from binary debug information (or use the distributed symbol
  zips in the case of a release)
- Run Daemon and trigger a crash using /injectFault which is dumped by Breakpad
  or the NaCl minidump code
- Run minidump_stackwalk to print the stack trace
- Verify that function and file names are present in the stack trace
"""

import argparse
import re
import os
import shutil
import subprocess
import sys
import traceback
import zipfile

if os.name == "nt":
    EXE = '.exe'
else:
    EXE = ""

def PathJoin(*paths):
    p = os.path.join(*paths)
    if EXE:
        p = p.replace("\\", "/") # for WSL
    return p

class Test:
    def __init__(self, name):
        self.name = name

    def Begin(self):
        self.status = "PASSED"
        print(f"===RUNNING: {self.name}===")

    def End(self):
        print(f"==={self.status}: {self.name}===")

    def Verify(self, cond, reason=None, fail=True):
        if not cond:
            if fail:
                if reason is not None:
                    print(f"FAILURE: {reason}")
                self.status = "FAILED"
                if GIVE_UP:
                    raise Exception("Giving up on first failure")
            else:
                print(f"WARNING: {reason}")

    def Go(self):
        self.Begin()
        try:
            self.Do()
        except Exception as e:
            traceback.print_exc()
            self.status = "FAILED"
        self.End()
        return self.status == "PASSED"

class BreakpadCrashTest(Test):
    def __init__(self, module, engine, tprefix, fault):
        super().__init__(module + "." + fault.replace(" ", "-"))
        self.engine = engine
        self.tprefix = tprefix
        self.fault = fault
        self.dir = PathJoin(TEMP_DIR, self.name)
        try:
            shutil.rmtree(self.dir)
        except FileNotFoundError:
            pass
        os.makedirs(self.dir)

    def Do(self):
        vmtype = "0" if SYMBOL_ZIPS else "1"
        print("Running Daemon...")
        p = subprocess.run([self.engine,
                            "-noforward", # catch stupid Linux persistent sockets (if gamelogic test...)
                            "-homepath", self.dir,
                            "-set", "vm.sgame.type", vmtype,
                            "-set", "vm.cgame.type", vmtype,
                            "-set", "vm.timeout", "30", # Timeout higher than the default since we might
                                                        # test on emulators that are too slow for real use
                            "-set", "sv_fps", "1000",
                            "-set", "common.framerate.max", "0",
                            "-set", "client.errorPopup", "0",
                            "-set", "server.private", "2",
                            "-set", "net_enabled", "0",
                            "-set", "common.framerate.max", "0",
                            "-set", "cg_navgenOnLoad", "0",
                            *DAEMON_USER_ARGS,
                            *["+devmap plat23"] * (self.tprefix == "sgame."),
                            "+delay 20f echo CRASHTEST_BEGIN",
                            f"+delay 20f {self.tprefix}injectFault {self.fault}",
                            "+delay 20f echo CRASHTEST_END",
                            "+delay 40f quit"],
                            stderr=subprocess.PIPE, check=bool(self.tprefix))
        dumps = os.listdir(PathJoin(self.dir, "crashdump"))
        assert len(dumps) == 1, dumps
        if BREAKPAD_DIR is None:
            return
        dump = PathJoin(self.dir, "crashdump", dumps[0])
        sw_out = PathJoin(TEMP_DIR, self.name + "_stackwalk.log")
        with open(sw_out, "a+") as sw_f:
            print(f"Extracting stack trace to '{sw_out}'...")
            sw_f.truncate(0)
            subprocess.run(Virtualize([PathJoin(BREAKPAD_DIR, "src/processor/minidump_stackwalk"), dump, SYMBOL_DIR]),
                           check=True, stdout=sw_f, stderr=sw_f)
            sw_f.seek(0)
            sw = sw_f.read()
        # Check both function names and filenames. On Linux it seems like only one of them works at a time??
        self.Verify(srcnames := ("Command.cpp" in sw), "source file names not found in trace", fail=False)
        self.Verify(funcnames := ("InjectFaultCmd::Run" in sw), "function names not found in trace", fail=False)
        self.Verify(srcnames or funcnames, "neither file nor function names found in trace")

def Virtualize(cmdline):
    bin, *args = cmdline
    if EXE:
        bin2 = bin.replace("\\", "/")
        if bin2.startswith("//wsl.localhost/"):
            parts = bin2.split("/")
            vm = parts[3]
            path = "/" + "/".join(parts[4:])
            return ["wsl", "-d", vm, "--", path] + args
        elif bin.endswith(".py"):
            return [sys.executable] + cmdline
    return cmdline

def ModulePath(module):
    base = {
        "dummyapp" : "dummyapp" + EXE,
        "server": "daemonded" + EXE,
        "ttyclient": "daemon-tty" + EXE,
        "client": "daemon" + EXE,
        "sgame": f"sgame-{NACL_ARCH}.nexe",
        "cgame": f"cgame-{NACL_ARCH}.nexe",
    }[module]
    return PathJoin(GAME_DIR, base)

class ModuleCrashTests(Test):
    def __init__(self, module, engine=None):
        super().__init__(module)
        self.engine = engine

    def Do(self):
        module = self.name
        if module == "sgame":
            eng = self.engine or "server"
            tprefix = "sgame."
        elif module == "cgame":
            tprefix = "cgame."
            eng = self.engine or "ttyclient"
        else:
            tprefix = ""
            eng = module
            assert os.path.isfile(PathJoin(GAME_DIR, "crash_server" + EXE))
        engine = ModulePath(eng)
        assert os.path.isfile(engine), engine

        if BREAKPAD_DIR is not None and not SYMBOL_ZIPS:
            target = ModulePath(module)
            assert os.path.isfile(target), target
            print(f"Symbolizing '{target}'...")
            subprocess.check_call(Virtualize([PathJoin(BREAKPAD_DIR, "symbolize.py"),
                                              "--symbol-directory", SYMBOL_DIR, target]))
        if FAULT:
            self.Verify(BreakpadCrashTest(module, engine, tprefix, FAULT).Go())
        else:
            self.DefaultTests(module, engine, tprefix)

    def DefaultTests(self, module, engine, tprefix):
        self.Verify(BreakpadCrashTest(module, engine, tprefix, "segfault").Go())
        if tprefix or not EXE:
            # apparently abort() is caught on Linux but not Windows
            self.Verify(BreakpadCrashTest(module, engine, tprefix, "abort").Go())
        if tprefix:
            self.Verify(BreakpadCrashTest(module, engine, tprefix, "exception").Go())
            self.Verify(BreakpadCrashTest(module, engine, tprefix, "throw").Go())

def ArgParser(usage=None):
    ap = argparse.ArgumentParser(
        usage=usage,
        description="Verify that Breakpad toolchain can produce usable stack traces."
                    " A Daemon build must be found in the current directory (or --game-dir). Also Breakpad's tools must be built in its source tree."
                    " If a symbols zip is found in the current directory, enter release validation mode: prebuilt symbols are used and VM type defaults to 0 (NaCl from paks)."
                    " Otherwise, enter end-to-end mode: symbols are produced from the binaries and VM type defaults to 1 (NaCl from PWD). In this mode you will likely need to provide pak paths via --daemon-args.")
    ap.add_argument("--game-dir", type=str, default=".", help="Path to Daemon (+ gamelogic) binaries")
    ap.add_argument("--breakpad-dir", type=str, default=BREAKPAD_DIR, help=r"Path to Breakpad repo containing built dump_syms and stackwalk binaries. It may be a \\wsl.localhost\ path on Windows hosts in order to symbolize NaCl.")
    ap.add_argument("--no-breakpad", action="store_true", help="Do not symbolize or stack-walk; only test for dump file existence")
    ap.add_argument("--fault", type=str, help="test this /injectFault arg(s) (space-separated) instead of default tests")
    ap.add_argument("--give-up", action="store_true", help="Stop after first test failure")
    ap.add_argument("--nacl-arch", type=str, choices=["amd64", "i686", "armhf"], default="amd64") # TODO auto-detect?
    ap.add_argument("module", nargs="*",
        default="server", # bogus default needed due to buggy argparse
        choices=["dummyapp", "server", "ttyclient", "client",
                 "cgame", "ttyclient:cgame", "client:cgame",
                 "sgame", "server:sgame", "ttyclient:sgame", "client:sgame"])
    return ap

BREAKPAD_DIR = os.path.abspath(PathJoin(
    os.path.dirname(os.path.realpath(__file__)), "../libs/breakpad"))

ap = ArgParser(
    usage=ArgParser().format_usage().rstrip().removeprefix("usage: ") + " [--daemon-args ARGS...]")
ap.add_argument("--daemon-args", nargs=argparse.REMAINDER, default=[],
                help="Extra arguments for Daemon (e.g. -pakpath)")
pa = ap.parse_args(sys.argv[1:])
GAME_DIR = pa.game_dir
BREAKPAD_DIR = None if pa.no_breakpad else pa.breakpad_dir
FAULT = pa.fault
if FAULT is not None:
    # Can be multi-arg e.g. "segfault thread" which is a single command meaning segfault in a non-main thread
    assert re.match(r"^\w+( \w+)*$", FAULT)
GIVE_UP = pa.give_up
DAEMON_USER_ARGS = pa.daemon_args
NACL_ARCH = pa.nacl_arch
SYMBOL_ZIPS = [p for p in os.listdir(GAME_DIR) if p.startswith("symbols") and p.endswith(".zip")]
modules = pa.module
if isinstance(modules, str):
    modules = ["server", "ttyclient", "sgame", "cgame"]

TEMP_DIR = "crashtest-tmp" # WSL relies on this being relative
SYMBOL_DIR = PathJoin(TEMP_DIR, "symbols")
os.makedirs(TEMP_DIR, exist_ok=True)
os.makedirs(SYMBOL_DIR, exist_ok=True)

if SYMBOL_ZIPS:
    print("Symbol zip(s) detected. Using release validation mode with pre-built symbols")
    if BREAKPAD_DIR:
        for z in SYMBOL_ZIPS:
            with zipfile.ZipFile(PathJoin(GAME_DIR, z), 'r') as z:
                z.extractall(SYMBOL_DIR)
    if sys.platform == "darwin":
        assert os.path.isdir(os.path.join(GAME_DIR, "Unvanquished.app"))
        DAEMON_USER_ARGS = ["-pakpath", os.path.join(GAME_DIR, "pkg")] + DAEMON_USER_ARGS
        GAME_DIR = os.path.join(GAME_DIR, "Unvanquished.app/Contents/MacOS")
else:
    print("No symbol zip detected. Using end-to-end Breakpad tooling test mode with dump_syms")

passed = True
for module in modules:
    passed &= ModuleCrashTests(*module.split(":")[::-1]).Go()
    if not passed and GIVE_UP:
        break
sys.exit(1 - passed)
