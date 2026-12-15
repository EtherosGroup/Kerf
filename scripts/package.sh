#!/bin/sh
# 生成发行包：kerf-<版本>-linux-x86_64.tar.gz
#
# 用法：scripts/package.sh [mortise 仓库路径]
# 环境：KERF_VERSION 覆盖版本号；MORTISEC / STDLIB 覆盖工具链路径；OUT 输出目录（缺省 dist）
# 布局：bin/kerf、lib/kerf/mortisec、lib/kerf/stdlib/mortise、LICENSE、NOTICE、README.md

set -eu
ROOT=$(cd "$(dirname "$0")/.." && pwd)
MORTISE=${1:-"${MORTISE_ROOT:-$ROOT/../mortise}"}
MORTISEC=${MORTISEC:-$MORTISE/compiler/build/mortisec}
STDLIB=${STDLIB:-$MORTISE/stdlib/mortise}
OUT=${OUT:-$ROOT/dist}

if [ ! -x "$MORTISEC" ]; then
    echo "缺少 mortisec：$MORTISEC" >&2
    exit 1
fi
if [ ! -d "$STDLIB" ]; then
    echo "缺少标准库目录：$STDLIB" >&2
    exit 1
fi

VERSION=${KERF_VERSION:-$(sed -n 's/.*KERF_VERSION() { return "\(.*\)"; }.*/\1/p' "$ROOT/src/version.mortise" | head -1)}
TRIPLE=linux-x86_64
NAME=kerf-$VERSION-$TRIPLE

KERF_MORTISEC=$MORTISEC KERF_STDLIB=$STDLIB "$ROOT/bootstrap.sh" >/dev/null
mkdir -p "$OUT"
STAGE=$OUT/$NAME
rm -rf "$STAGE"
mkdir -p "$STAGE/bin" "$STAGE/lib/kerf/stdlib"
cp "$ROOT/build/bin/kerf" "$STAGE/bin/kerf"
cp "$MORTISEC" "$STAGE/lib/kerf/mortisec"
cp -R "$STDLIB" "$STAGE/lib/kerf/stdlib/mortise"
cp "$ROOT/LICENSE" "$ROOT/NOTICE" "$ROOT/README.md" "$STAGE/"

tar -czf "$OUT/$NAME.tar.gz" -C "$OUT" "$NAME"
rm -rf "$STAGE"
(cd "$OUT" && sha256sum "$NAME.tar.gz" > SHA256SUMS)
echo "$NAME.tar.gz"
