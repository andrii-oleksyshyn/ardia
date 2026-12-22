#!/usr/bin/env bash
set -uo pipefail
here=$(cd "$(dirname "$0")" && pwd); out=$here/out; mkdir -p "$out"
unset ARDIA_DATA_DIR ARDIA_CONFIG_HOME XDG_CONFIG_HOME XDG_DATA_HOME XDG_STATE_HOME XDG_CACHE_HOME
( set -e
sudo apt-get update -qq
sudo apt-get install -y -qq --no-install-recommends xvfb openbox xdotool wmctrl imagemagick libegl1 libegl-mesa0 libgl1-mesa-dri libgles2 >/dev/null
curl -sfL -o "$RUNNER_TEMP/ardia.tar.xz" "https://github.com/ardia-browser/ardia/releases/download/v0.2.53-nightly.6/Ardia-0.2.53-nightly.6-linux-x64.tar.xz"
echo "4ad46cca700249c8d1a3d9fec67e6085aa4b2fdd1353b41c469e7efdaec0ee1d  $RUNNER_TEMP/ardia.tar.xz" | sha256sum -c -
) & fetching=$!
lib=$(CARGO_INCREMENTAL=0 scripts/linux/build-gpui.sh app-lib --cpu x64 --profile ci-package --target-dir "$PWD/target" 2> "$out/build.log" | tail -1); tail -2 "$out/build.log"; echo "built $lib"; [ -f "$lib" ] || exit 1
wait $fetching || exit 1
mkdir -p "$RUNNER_TEMP/nightly"; tar -xJf "$RUNNER_TEMP/ardia.tar.xz" -C "$RUNNER_TEMP/nightly"
nightly=$(dirname "$(dirname "$(find "$RUNNER_TEMP/nightly" -path '*/bin/ardia' | head -1)")")
cp -a "$nightly" "$RUNNER_TEMP/fixed"; cp "$lib" "$RUNNER_TEMP/fixed/lib/ardia/libardia_app.so"
cat > "$RUNNER_TEMP/serve.py" <<'P'
import http.server, sys
class H(http.server.BaseHTTPRequestHandler):
    def do_GET(self):
        with open(sys.argv[1], "a") as log: log.write(self.path + "\n")
        body = f"<title>{self.path}</title><h1>{self.path}</h1>".encode()
        self.send_response(200); self.send_header("Content-Type", "text/html"); self.send_header("Content-Length", str(len(body))); self.end_headers(); self.wfile.write(body)
    def log_message(self, *a): pass
http.server.ThreadingHTTPServer(("127.0.0.1", 80), H).serve_forever()
P
touch "$out/requests.log"; sudo python3 "$RUNNER_TEMP/serve.py" "$out/requests.log" & sleep 1
export DISPLAY=:97 XDG_CURRENT_DESKTOP=GNOME XDG_SESSION_TYPE=x11 LANG=C.UTF-8
Xvfb :97 -screen 0 1280x900x24 -nolisten tcp +extension GLX & sleep 2; openbox & sleep 1
rule() { mkdir -p "$(dirname "$2")"; echo "{\"hooks\":[{\"name\":\"$1\",\"on\":\"tab.opening\",\"rewrite\":[{\"match\":\"http://127.0.0.1/$1*\",\"to\":\"{origin}{path}\"}]}]}" > "$2"; }
start() {
  local app=$1 home=$2 config=$3 log=$4
  HOME=$home XDG_CONFIG_HOME=$config RUST_LOG=info "$app/bin/ardia" --no-onboarding --ozone-platform=x11 --password-store=basic --no-sandbox > "$log" 2>&1 & pid=$!
  for _ in $(seq 60); do xdotool search --onlyvisible --class ardia >/dev/null 2>&1 && break; sleep 0.5; done; sleep 6
}
stop() { pkill -f "$1/"; wait $pid 2>/dev/null; sleep 1; }
type_address() { xdotool key ctrl+l; sleep 1; xdotool type --delay 30 "$1"; sleep 0.5; xdotool key Return; }
check() {
  local side=$1 app=$2 address=$3 want=$4 config_in=$5 home config before seen name; shift 5
  name=$side-$(echo "$*" | tr ' ' '+')-$address; home=$RUNNER_TEMP/h/$name; config=$home/$config_in; mkdir -p "$home"
  for place in "$@"; do case $place in
    own) rule own "$config/ardia/hooks.json";;
    inner) rule inner "$config/ardia/config/hooks.json";;
    home) rule home "$home/.config/ardia/hooks.json";;
  esac; done
  before=$(wc -l < "$out/requests.log")
  start "$app" "$home" "$config" "$out/$name.log"
  type_address "http://127.0.0.1/$address?tracking=1"
  for _ in $(seq 40); do tail -n +$((before + 1)) "$out/requests.log" | grep -q "^/$address" && break; sleep 0.5; done
  seen=$(tail -n +$((before + 1)) "$out/requests.log" | grep "^/$address" | head -1)
  case $seen in "/$address") seen=applied;; "/$address?tracking=1") seen=not-applied;; *) seen=no-request;; esac
  import -window root "$out/$name.png"
  local verdict=OK; [ "$seen" = "$want" ] || verdict=BAD
  echo "RESULT $verdict $side | files: ${*:-none} | rule of '$address': $seen | expected: $want"
  grep -iE "more than one|panicked" "$out/$name.log" | sed "s#$RUNNER_TEMP#T#g" | cut -c1-200 | sort -u | head -4
  stop "$app"
}
fixed=$RUNNER_TEMP/fixed
check before "$nightly" own applied .config own
check before "$nightly" inner not-applied .config inner
check before "$nightly" home not-applied cfg home
check after "$fixed" own applied .config own
check after "$fixed" inner applied .config inner
check after "$fixed" home applied cfg home
check after "$fixed" own applied cfg own inner home
check after "$fixed" inner not-applied cfg own inner home
check after "$fixed" home not-applied cfg own inner home
check after "$fixed" own not-applied .config
mkdir -p "$RUNNER_TEMP/h/look"; start "$nightly" "$RUNNER_TEMP/h/look" "$RUNNER_TEMP/h/look/.config" "$out/look.log"
type_address "http://127.0.0.1/first"; sleep 4
echo "LOOK focus $(xdotool getwindowfocus) $(xdotool getwindowfocus getwindowname 2>&1)"; xdotool key ctrl+l; sleep 2; import -window root "$out/look-1.png"
xdotool type --delay 30 "http://127.0.0.1/second"; sleep 1; import -window root "$out/look-2.png"; xdotool key Return; sleep 3
xdotool mousemove 700 500 click 1; sleep 1; xdotool key ctrl+l; sleep 2; import -window root "$out/look-3.png"; xdotool type --delay 30 "http://127.0.0.1/third"; xdotool key Return; sleep 3
grep -c "^/second" "$out/requests.log" | sed 's/^/LOOK second address arrived: /'; grep -c "^/third" "$out/requests.log" | sed 's/^/LOOK after a click, third address arrived: /'
stop "$nightly"
tar -C "$here" -czf "$here/out.tgz" out
