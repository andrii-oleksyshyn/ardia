set -uo pipefail
run=$1; v=0.2.53-nightly.6; W=/c/io; mkdir -p $W io-out; f=Ardia-$v-windows-x64-setup.exe; rel=https://github.com/ardia-browser/ardia/releases/download/v$v
(choco install -y ffmpeg --no-progress > /tmp/choco.log 2>&1 || tail -5 /tmp/choco.log) & c=$!
curl -fsSL --retry 3 -o $W/$f $rel/$f; test "$(sha256sum $W/$f | cut -d' ' -f1)" = "$(curl -fsSL $rel/$f.sha256 | grep -oE '[0-9a-f]{64}')" || { echo "PEEK bad installer"; exit 1; }
MSYS_NO_PATHCONV=1 $W/$f /VERYSILENT /SUPPRESSMSGBOXES /NORESTART /CURRENTUSER '/DIR=C:\io\app' '/LOG=C:\io\setup.log' || { tail -20 $W/setup.log; exit 1; }
taskkill //F //IM Ardia.exe >/dev/null 2>&1 || true; x=$(dirname "$(find $W/app -name Ardia.exe | head -1)"); python -m pip install -q psutil; wait $c; export PATH="$PATH:/c/ProgramData/chocolatey/bin"; command -v ffmpeg
IO_FILM='C:\io\before.mp4' python -u scripts/io/win_peek.py "$(cygpath -w "$x")" 'C:\io\film1' before | tee io-out/film-before.txt; cp $W/before.mp4 io-out/ || true
b=$(cygpath -u "$AGENT_DOWNLOADS")/$run/windows-x64-bins; ls "$b"; command -v zstd || choco install -y zstandard --no-progress >/dev/null; zstd -dqf "$b/ardia_app_host.dll.zst" -o $W/new.dll || exit 1
old=$(find "$x" -iname 'ardiaapp.dll' | head -1); echo "PEEK replacing $old $(sha256sum "$old" | cut -c1-10) with $(sha256sum $W/new.dll | cut -c1-10)"; cp -f $W/new.dll "$old" || exit 1
IO_FILM='C:\io\after.mp4' python -u scripts/io/win_peek.py "$(cygpath -w "$x")" 'C:\io\film2' after | tee io-out/film-after.txt; cp $W/after.mp4 io-out/ || true
python -u scripts/io/win_peek.py "$(cygpath -w "$x")" 'C:\io\run1' fixed | tee io-out/peek-fixed.txt; tail -c 90000 $W/run1/ardia.log > io-out/ardia-fixed.log
exit 0
