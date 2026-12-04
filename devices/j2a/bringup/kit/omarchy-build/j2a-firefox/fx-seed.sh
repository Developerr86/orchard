#!/bin/bash
# J2A: a clean Firefox profile for the image (no browsing, made offline): two runs of 60 s with the image's
# defaults, in a private mount namespace where ~tablet/.config/mozilla and ~tablet/.cache/mozilla are empty
# directories, so the profile is made at its final paths without touching the session's own. Then what is
# per-person or per-session is removed (keys, logins, cookies, site storage, session, telemetry state) and the
# rest packed: the profile list, the profile, and its startup cache. Run as root on the iPad.
set -euo pipefail
W=/tmp/fxseed
rm -rf /tmp/fxseed; mkdir -p /tmp/fxseed/config /tmp/fxseed/cache; chown -R 1000:1000 /tmp/fxseed
unshare -m bash -euo pipefail -c '
  mount --make-rprivate /
  mount --bind /tmp/fxseed/config /home/tablet/.config/mozilla
  mount --bind /tmp/fxseed/cache /home/tablet/.cache/mozilla
  python3 /root/fxrun.py 60
  python3 /root/fxrun.py 60
'
cd $W/config/firefox
P=$(sed -n "s/^Path=//p" profiles.ini | head -1)
test -n "$P" -a -d "$P"
( cd "$P"
  rm -rf lock .parentlock key4.db logins.db logins*.json cert9.db pkcs11.txt cookies.sqlite* webappsstore.sqlite* \
    storage/default storage/temporary sessionstore* sessionCheckpoints.json datareporting saved-telemetry-pings \
    crashes minidumps cache2 times.json bounce-tracking-protection.sqlite* SiteSecurityServiceState.bin \
    AlternateServices.bin protections.sqlite* 2>/dev/null || true
  # per-profile random identifiers in prefs.js: Firefox makes new ones
  sed -i -E "/toolkit\.telemetry\.cachedClientID|toolkit\.profiles\.storeID|impressionId|\.lastUpdateTime\.|browser\.startup\.couldRestoreSession|toolkit\.startup\.last_success/d" prefs.js )
# packed relative to the home directory: .config/mozilla/firefox and .cache/mozilla/firefox
mkdir -p /tmp/fxseed/home/.config/mozilla /tmp/fxseed/home/.cache/mozilla
mv /tmp/fxseed/config/firefox /tmp/fxseed/home/.config/mozilla/firefox
mv /tmp/fxseed/cache/firefox /tmp/fxseed/home/.cache/mozilla/firefox
tar -czf /tmp/fx-seed.tgz --owner=1000 --group=1000 -C /tmp/fxseed/home .config/mozilla .cache/mozilla
echo "profile $P; $(tar -tzf /tmp/fx-seed.tgz | wc -l) entries, $(du -h /tmp/fx-seed.tgz | cut -f1)"
