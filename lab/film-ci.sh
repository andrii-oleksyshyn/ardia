set -uo pipefail
command -v ffmpeg >/dev/null || HOMEBREW_NO_AUTO_UPDATE=1 brew install -q ffmpeg >/dev/null 2>&1; command -v ffmpeg
v=0.2.53-nightly.6; n=$HOME/nightly; mkdir -p "$n"
curl -fsSL -o "$n/a.zip" "https://github.com/ardia-browser/ardia/releases/download/v$v/Ardia-$v.zip"; ditto -xk "$n/a.zip" "$n/x"
engine="$(find "$n/x" -maxdepth 2 -name Ardia.app | head -1)/Contents/Frameworks/Chromium Framework.framework"
i=crates/ardia-app/src/extensions/icons.rs; e=crates/ardia-app/src/extensions.rs; b=crates/ardia-app/src/coordinator/bridge.rs
cp $i /tmp/i; cp $e /tmp/e; cp $b /tmp/b
build() { scripts/build-gpui-macos.sh --framework "$engine" --out "$HOME/$1" > "/tmp/build-$1" 2>&1 || { tail -30 "/tmp/build-$1"; exit 1; }; echo "built $1"; }
slow() { python3 - <<'P'
p='crates/ardia-app/src/extensions/icons.rs'; s=open(p).read(); a="                let actions = pending.upgrade()?;\n"; assert s.count(a)==1
open(p,'w').write(s.replace(a,"                std::thread::sleep(std::time::Duration::from_millis(80));\n"+a))
P
}
build fixed; slow || exit 1; build fixed-slow
cp lab/icons-main.rs $i; sed -i '' 's/pub(crate) use icons::{ActionIconCache, TabActions};/pub(crate) use icons::TabActions;/' $e; sed -i '' '/extension_action_icons: crate::extensions::ActionIconCache/d' $b
build main; slow || exit 1; build main-slow
for s in main fixed main-slow fixed-slow; do node lab/film.mjs "$s" "$HOME/$s/Ardia.app"; done
out=target/flicker
for k in "" -slow; do
  l=$(ls $out/main$k-window-0-0.mp4) r=$(ls $out/fixed$k-window-0-0.mp4)
  ffmpeg -v error -y -i "$l" -i "$r" -filter_complex "[0]crop=640:56:iw-640:4,scale=1280:-2:flags=neighbor,setpts=PTS-STARTPTS[a];[1]crop=640:56:iw-640:4,scale=1280:-2:flags=neighbor,setpts=PTS-STARTPTS[b];[a]pad=iw:ih+10:0:0:gray[a];[a][b]vstack=inputs=2:shortest=1[v]" -map "[v]" -r 60 -c:v libx264 -crf 18 -pix_fmt yuv420p -movflags +faststart "$out/pair$k.mp4"
done
ls -la $out; exit 0
