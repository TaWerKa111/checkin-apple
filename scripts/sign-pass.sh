#!/bin/bash
set -euo pipefail
umask 077
: "${PASS_CERT:?Provide the Pass Type ID certificate in PEM format}"
: "${PASS_KEY:?Provide its private key in PEM format}"
: "${WWDR_CERT:?Provide the issuing Apple WWDR certificate in PEM format}"
: "${DEVELOPMENT_TEAM:?Provide the Apple team identifier}"
[[ $# -eq 2 && "$2" == *.pkpass && ! -e "$2" ]] || { echo "Usage: sign-pass.sh card.json new-file.pkpass" >&2; exit 2; }
root=$(cd "$(dirname "$0")/.." && pwd)
stage=$(mktemp -d)
trap 'rm -rf "$stage"' EXIT
python3 - "$1" "$stage/pass.json" <<'PY'
import json, os, re, sys, uuid
with open(sys.argv[1]) as f:
    data = json.load(f)
name, km, team = data["name"], data["km"], os.environ["DEVELOPMENT_TEAM"]
if not (isinstance(name, str) and 0 < len(name) <= 256 and type(km) is int and
        0 <= km <= 99999999 and re.fullmatch("[A-Z0-9]{10}", team)):
    raise ValueError("Invalid vehicle card or team")
with open(sys.argv[2], "w") as f:
    json.dump(dict(formatVersion=1, passTypeIdentifier="pass.tech.dadg.CheckIn",
                   serialNumber=str(uuid.UUID(data["serial"])).upper(), teamIdentifier=team,
                   organizationName="Check-in", description="Карточка автомобиля",
                   backgroundColor="rgb(23, 43, 77)", foregroundColor="rgb(255, 255, 255)",
                   labelColor="rgb(185, 209, 246)", logoText="Check-in",
                   generic=dict(primaryFields=[dict(key="car", label="АВТОМОБИЛЬ", value=name)],
                                secondaryFields=[dict(key="km", label="ПРОБЕГ", value=f"{km} км")])), f)
PY
for scale in 1 2 3; do
    suffix="@$scale"x
    if [[ $scale == 1 ]]; then suffix=""; fi
    sips -z "$((29 * scale))" "$((29 * scale))" "$root/Resources/Brand.xcassets/AppIcon.appiconset/mobile.png" \
        --out "$stage/icon$suffix.png" >/dev/null
done
python3 - "$stage" <<'PY'
import hashlib, json, pathlib, sys
folder = pathlib.Path(sys.argv[1])
files = {p.name: hashlib.sha1(p.read_bytes()).hexdigest() for p in folder.iterdir()}
(folder / "manifest.json").write_text(json.dumps(files, sort_keys=True))
PY
openssl smime -binary -sign -certfile "$WWDR_CERT" -signer "$PASS_CERT" -inkey "$PASS_KEY" \
    -in "$stage/manifest.json" -out "$stage/signature" -outform DER
openssl smime -verify -binary -inform DER -in "$stage/signature" -content "$stage/manifest.json" -noverify -out /dev/null
(cd "$stage" && zip -q -X card.zip pass.json icon*.png manifest.json signature)
mv -n "$stage/card.zip" "$2"
