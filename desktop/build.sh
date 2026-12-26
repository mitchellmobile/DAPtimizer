#!/bin/zsh
# Builds "DAPtimizer for Windows" and "DAPtimizer for Linux", each with a file to hand out. "build.sh windows" or "build.sh linux" builds one.
# Needs the .NET 10 SDK; set DOTNET to its path if it isn't installed. The Linux one also needs uv.
set -e; setopt null_glob
cd "$(dirname "$0")"; HERE="$PWD"; export DOTNET_CLI_TELEMETRY_OPTOUT=1 DOTNET_NOLOGO=1
publish() { rm -rf "$2"; "${DOTNET:-dotnet}" publish app -c Release -r $1 --self-contained -p:DebugType=none -o "$2"; rm -f "$2"/lib*.pdb "$2"/lib*.so.dbg "$2"/createdump*; cp "Third-party software.txt" "$2/"; cp self_test.py "$2/engine/" }

windows() {
  local D="DAPtimizer for Windows"; publish win-x64 "$D"
  ditto tools "$D/engine"; cp "Check this PC.bat" "$D/"
  rm -f "$D.zip"; ditto -c -k --norsrc --noextattr --keepParent "$D" "$D.zip"
}

linux() {
  local D="DAPtimizer for Linux"; publish linux-x64 "$D"
  if [ ! -d linux/python ]; then  # a private Python with the two libraries the engine needs
    local W=$(mktemp -d) P="$HERE/linux/python"
    uv python install -q --no-bin --install-dir "$W" cpython-3.12-linux-x86_64-gnu
    cp -R "$(ls -d "$W"/cpython-3.12.*-linux-x86_64-gnu | head -1)" "$P"
    uv pip install -q --python-platform x86_64-manylinux_2_28 --python-version 3.12 --only-binary :all: --target "$P/lib/python3.12/site-packages" "mutagen==1.47.0" "pillow>=11,<13"
    (cd "$P"; rm -rf include share lib/tcl* lib/tk* lib/itcl* lib/thread* lib/pkgconfig lib/python3.12/{test,idlelib,tkinter,turtledemo,ensurepip,lib2to3,pydoc_data,config-*} lib/python3.12/site-packages/{pip,pip-*,setuptools*,bin,share,README.txt} lib/python3.12/lib-dynload/_tkinter*
      find bin ! -name python3.12 ! -type d -delete; ln -sf python3.12 bin/python3; find . -name __pycache__ -type d -prune -exec rm -rf {} +)
    rm -rf "$W"
  fi
  [ -x linux/python/bin/python3.12 ] || { echo "error: linux/python is incomplete. Delete it and build again to remake it."; exit 1; }
  cp -R linux/python "$D/engine/python"; cp app/icon.png "$D/"; cp linux/*.sh linux/*.txt "$D/"
  chmod +x "$D/DAPtimizer" "$D"/*.sh
  rm -f "$D.tar.gz"; COPYFILE_DISABLE=1 tar --no-xattrs --no-mac-metadata --uid 0 --gid 0 --uname root --gname root -czf "$D.tar.gz" "$D"
}

[ "$1" = linux ] || windows
[ "$1" = windows ] || linux
echo built
