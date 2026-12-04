#!/usr/bin/python3
"""J2A: Firefox defaults for the iPad3,3, appended to omarchy-a's AutoConfig file (defaultPref: the user may still
change any). Measured on the iPad (a fresh profile, 75 s from launch): 70-76 s of CPU and 11 processes stock,
55 s and 7 tuned; about 280 MiB less resident. Usage: fx-prefs.py ROOT"""
import sys
from pathlib import Path
cfg = Path(sys.argv[1]) / "usr/lib/firefox/omarchy-a.cfg"
s = cfg.read_text()
MARK = "// J2A (iPad3,3)"
if MARK in s:
    print("fx-prefs: already there"); sys.exit(0)
block = MARK + """: two Cortex-A9 cores, 1 GB, software rendering, and a RAM overlay for a disk.
// One process per site (Fission) and a spare content process cost memory the iPad does not have; the disk
// cache is RAM here anyway; the rest is background work (telemetry, studies, sponsored and Pocket feeds, the
// local AI features, speculative connections) and the chrome's cosmetic animations, all drawn by the CPU.
// Accessibility stays off: there is no screen reader on this desktop, and an at-spi client turns it on.
defaultPref("fission.autostart", false);
defaultPref("dom.ipc.processPrelaunch.enabled", false);
defaultPref("browser.cache.disk.enable", false);
defaultPref("browser.cache.memory.capacity", 32768);
defaultPref("toolkit.cosmeticAnimations.enabled", false);
defaultPref("browser.ml.enable", false);
defaultPref("browser.ml.chat.enabled", false);
defaultPref("extensions.pocket.enabled", false);
defaultPref("browser.newtabpage.activity-stream.feeds.section.topstories", false);
defaultPref("browser.newtabpage.activity-stream.showSponsored", false);
defaultPref("browser.newtabpage.activity-stream.showSponsoredTopSites", false);
defaultPref("browser.newtabpage.activity-stream.feeds.telemetry", false);
defaultPref("browser.newtabpage.activity-stream.telemetry", false);
defaultPref("datareporting.healthreport.uploadEnabled", false);
defaultPref("datareporting.policy.dataSubmissionEnabled", false);
defaultPref("toolkit.telemetry.enabled", false);
defaultPref("toolkit.telemetry.unified", false);
defaultPref("app.normandy.enabled", false);
defaultPref("app.shield.optoutstudies.enabled", false);
defaultPref("network.dns.disablePrefetch", true);
defaultPref("network.http.speculative-parallel-limit", 0);
defaultPref("browser.urlbar.speculativeConnect.enabled", false);
defaultPref("accessibility.force_disabled", 1);
defaultPref("browser.aboutwelcome.enabled", false);
defaultPref("browser.shell.checkDefaultBrowser", false);
"""
cfg.write_text(s.rstrip("\n") + "\n" + block)
print("fx-prefs: appended", block.count("defaultPref"), "defaults to", cfg)
