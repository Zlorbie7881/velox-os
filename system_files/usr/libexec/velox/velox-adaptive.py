#!/usr/bin/env python3
"""
VeloxOS Adaptive Performance Engine (velox-adaptive)

Continuously monitors running workloads and power state using only the Python
standard library, then dynamically switches:
  - sched_ext CPU scheduler via scx_loader (scxctl / gdbus / dbus-send)
  - System power profile via powerprofilesctl (tuned-ppd / power-profiles-daemon)

Profiles:
  gaming      -> scx_lavd    + performance
  workstation -> scx_rusty   + balanced (or performance on AC)
  desktop     -> scx_bpfland + balanced
  powersave   -> scx_bpfland + power-saver
"""

import configparser
import json
import logging
import os
import shutil
import signal
import subprocess
import sys
import time
from pathlib import Path
from typing import Optional, Set, Tuple

CONFIG_PATH = Path("/etc/velox/adaptive.conf")
RUN_DIR = Path("/run/velox")
OVERRIDE_PATH = RUN_DIR / "profile-override"
STATE_PATH = RUN_DIR / "adaptive-state.json"
SCX_STATE_PATH = Path("/sys/kernel/sched_ext/state")

GAMING_TOKENS = (
    "gamescope",
    "steam_app_",
    "wine64-preloader",
    "wine-preloader",
    "wineserver",
    "proton",
    "lutris",
    "heroic",
    "mangohud",
    "retroarch",
    "rpcs3",
    "dolphin-emu",
    "pcsx2",
    "ryujinx",
    "gamemoded",
)

WORKSTATION_CMDS = {
    "gcc",
    "g++",
    "cc1",
    "cc1plus",
    "clang",
    "clang++",
    "lld",
    "rustc",
    "cargo",
    "ninja",
    "make",
    "cmake",
    "blender",
    "ffmpeg",
    "handbrakecli",
    "buildah",
    "podman",
    "qemu-system-x86_64",
}

PROFILE_MAP = {
    "gaming": ("scx_lavd", "performance", "gaming"),
    "workstation": ("scx_rusty", "balanced", "auto"),
    "desktop": ("scx_bpfland", "balanced", "auto"),
    "powersave": ("scx_bpfland", "power-saver", "powersave"),
}

_RUNNING = True


def _handle_signal(signum: int, _frame: object) -> None:
    global _RUNNING
    logging.info("Received signal %s; shutting down velox-adaptive.", signum)
    _RUNNING = False


def load_config() -> Tuple[str, int, int, int, float]:
    cfg = configparser.ConfigParser()
    mode = "auto"
    poll_interval = 5
    enter_hyst = 2
    exit_hyst = 3
    load_ratio = 0.5

    if CONFIG_PATH.is_file():
        try:
            cfg.read(CONFIG_PATH)
            sec = cfg["adaptive"]
            mode = sec.get("mode", mode).strip().lower()
            poll_interval = max(2, sec.getint("poll_interval_seconds", poll_interval))
            enter_hyst = max(1, sec.getint("enter_hysteresis", enter_hyst))
            exit_hyst = max(1, sec.getint("exit_hysteresis", exit_hyst))
            load_ratio = max(0.1, sec.getfloat("workstation_load_ratio", load_ratio))
        except Exception as exc:
            logging.warning("Failed to parse %s: %s (using defaults)", CONFIG_PATH, exc)

    return mode, poll_interval, enter_hyst, exit_hyst, load_ratio


def read_override(config_mode: str) -> Optional[str]:
    if OVERRIDE_PATH.is_file():
        try:
            val = OVERRIDE_PATH.read_text(encoding="utf-8").strip().lower()
            if val in PROFILE_MAP:
                return val
            if val == "auto":
                return None
        except OSError:
            pass
    if config_mode in PROFILE_MAP:
        return config_mode
    return None


def is_on_ac_power() -> bool:
    ps_root = Path("/sys/class/power_supply")
    if not ps_root.is_dir():
        return True
    found_battery = False
    for entry in ps_root.iterdir():
        type_file = entry / "type"
        if not type_file.is_file():
            continue
        try:
            ptype = type_file.read_text(encoding="utf-8").strip()
            if ptype == "Mains":
                online = (entry / "online").read_text(encoding="utf-8").strip()
                if online == "1":
                    return True
            elif ptype == "Battery":
                found_battery = True
                status = (entry / "status").read_text(encoding="utf-8").strip()
                if status in ("Charging", "Full", "Not charging"):
                    return True
        except OSError:
            continue
    return not found_battery


def scan_processes() -> Tuple[bool, bool]:
    gaming = False
    workstation = False
    proc = Path("/proc")
    try:
        entries = list(proc.iterdir())
    except OSError:
        return False, False

    for entry in entries:
        if not entry.name.isdigit():
            continue
        try:
            comm = (entry / "comm").read_text(encoding="utf-8", errors="ignore").strip().lower()
            if comm in WORKSTATION_CMDS:
                workstation = True
            for tok in GAMING_TOKENS:
                if tok in comm:
                    # Only count gamemoded if active? Still treat real game tokens directly
                    if tok != "gamemoded":
                        gaming = True
                        break
            if not gaming:
                cmdline = (entry / "cmdline").read_bytes().decode("utf-8", errors="ignore").lower()
                if any(tok in cmdline for tok in ("steam_app_", "gamescope", "wine64-preloader", "proton")):
                    gaming = True
            if gaming:
                return True, workstation
        except OSError:
            continue

    return gaming, workstation


def get_load_average_1m() -> float:
    try:
        return float(os.getloadavg()[0])
    except OSError:
        return 0.0


def sched_ext_available() -> bool:
    return SCX_STATE_PATH.is_file()


def switch_scheduler(sched: str, scx_mode: str) -> bool:
    if not sched_ext_available():
        logging.debug("sched_ext not exposed in /sys/kernel/sched_ext/state; skipping %s", sched)
        return False

    if shutil.which("scxctl"):
        cmd = ["scxctl", "switch", "--sched", sched, "--mode", scx_mode]
        try:
            res = subprocess.run(cmd, capture_output=True, text=True, timeout=10, check=False)
            if res.returncode == 0:
                return True
            # Fallback to positional syntax used by older scxctl versions
            res2 = subprocess.run(
                ["scxctl", "switch", sched],
                capture_output=True,
                text=True,
                timeout=10,
                check=False,
            )
            if res2.returncode == 0:
                return True
        except Exception as exc:
            logging.warning("scxctl switch failed: %s", exc)

    mode_num = {"auto": "0", "gaming": "1", "powersave": "2", "lowlatency": "3", "server": "4"}.get(
        scx_mode, "0"
    )
    if shutil.which("gdbus"):
        try:
            res = subprocess.run(
                [
                    "gdbus",
                    "call",
                    "--system",
                    "--dest",
                    "org.scx.Loader",
                    "--object-path",
                    "/org/scx/Loader",
                    "--method",
                    "org.scx.Loader.SwitchScheduler",
                    sched,
                    mode_num,
                ],
                capture_output=True,
                text=True,
                timeout=10,
                check=False,
            )
            if res.returncode == 0:
                return True
        except Exception as exc:
            logging.warning("gdbus org.scx.Loader call failed: %s", exc)

    if shutil.which("dbus-send"):
        try:
            res = subprocess.run(
                [
                    "dbus-send",
                    "--system",
                    "--print-reply",
                    "--dest=org.scx.Loader",
                    "/org/scx/Loader",
                    "org.scx.Loader.SwitchScheduler",
                    f"string:{sched}",
                    f"uint32:{mode_num}",
                ],
                capture_output=True,
                text=True,
                timeout=10,
                check=False,
            )
            return res.returncode == 0
        except Exception as exc:
            logging.warning("dbus-send org.scx.Loader call failed: %s", exc)

    return False


def switch_power_profile(power_profile: str) -> bool:
    if not shutil.which("powerprofilesctl"):
        return False
    try:
        res = subprocess.run(
            ["powerprofilesctl", "set", power_profile],
            capture_output=True,
            text=True,
            timeout=5,
            check=False,
        )
        return res.returncode == 0
    except Exception as exc:
        logging.warning("powerprofilesctl failed: %s", exc)
        return False


def write_state(profile: str, sched: str, power: str, mode: str, on_ac: bool) -> None:
    try:
        RUN_DIR.mkdir(parents=True, exist_ok=True)
        payload = {
            "profile": profile,
            "scheduler": sched,
            "power_profile": power,
            "mode": mode,
            "on_ac": on_ac,
            "timestamp": int(time.time()),
        }
        tmp = STATE_PATH.with_suffix(".tmp")
        tmp.write_text(json.dumps(payload, indent=2) + "\n", encoding="utf-8")
        tmp.replace(STATE_PATH)
    except OSError as exc:
        logging.debug("Failed to write state file: %s", exc)


def apply_profile(profile: str, mode: str, on_ac: bool) -> None:
    sched, power, scx_mode = PROFILE_MAP[profile]
    if profile == "workstation" and on_ac:
        power = "performance"
    logging.info("Applying profile=%s (sched=%s, scx_mode=%s, power=%s, ac=%s)", profile, sched, scx_mode, power, on_ac)
    switch_scheduler(sched, scx_mode)
    switch_power_profile(power)
    write_state(profile, sched, power, mode, on_ac)


def detect_target_profile(load_ratio: float, on_ac: bool) -> str:
    gaming, workstation = scan_processes()
    if gaming:
        return "gaming"
    cpus = max(1, os.cpu_count() or 1)
    if workstation and get_load_average_1m() >= (cpus * load_ratio):
        return "workstation"
    if not on_ac:
        return "powersave"
    return "desktop"


def main() -> int:
    logging.basicConfig(
        level=logging.INFO,
        format="%(levelname)s [velox-adaptive] %(message)s",
        stream=sys.stdout,
    )
    signal.signal(signal.SIGTERM, _handle_signal)
    signal.signal(signal.SIGINT, _handle_signal)

    RUN_DIR.mkdir(parents=True, exist_ok=True)
    config_mode, poll_interval, enter_hyst, exit_hyst, load_ratio = load_config()
    logging.info(
        "Started velox-adaptive (mode=%s, poll=%ss, enter_hyst=%s, exit_hyst=%s)",
        config_mode,
        poll_interval,
        enter_hyst,
        exit_hyst,
    )

    current_profile: Optional[str] = None
    pending_profile: Optional[str] = None
    pending_count = 0

    while _RUNNING:
        on_ac = is_on_ac_power()
        override = read_override(config_mode)

        if override is not None:
            if current_profile != override:
                apply_profile(override, "manual", on_ac)
                current_profile = override
            pending_profile = None
            pending_count = 0
        else:
            desired = detect_target_profile(load_ratio, on_ac)
            if current_profile is None:
                apply_profile(desired, "auto", on_ac)
                current_profile = desired
                pending_profile = None
                pending_count = 0
            elif desired == current_profile:
                pending_profile = None
                pending_count = 0
            else:
                threshold = enter_hyst if desired in ("gaming", "workstation") else exit_hyst
                if pending_profile == desired:
                    pending_count += 1
                else:
                    pending_profile = desired
                    pending_count = 1

                if pending_count >= threshold:
                    apply_profile(desired, "auto", on_ac)
                    current_profile = desired
                    pending_profile = None
                    pending_count = 0

        time.sleep(poll_interval)

    return 0


if __name__ == "__main__":
    raise SystemExit(main())
