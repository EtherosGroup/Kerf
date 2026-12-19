#!/bin/sh
# kerf 端到端回归：临时目录里跑完整命令集
# 依赖：已构建的 mortisec（KERF_MORTISEC）与标准库（KERF_STDLIB），缺省取 ../mortise
# 输出：每条用例 PASS / FAIL，结尾汇总；有失败退出码 1

ROOT=$(cd "$(dirname "$0")/.." && pwd)
MORTISE=${MORTISE_ROOT:-$(cd "$ROOT/../mortise" 2>/dev/null && pwd)}
export KERF_MORTISEC=${KERF_MORTISEC:-$MORTISE/compiler/build/mortisec}
export KERF_STDLIB=${KERF_STDLIB:-$MORTISE/stdlib/mortise}
KERF=$ROOT/build/bin/kerf

fail=0
pass=0

ok() {
    pass=$((pass + 1))
    echo "PASS(kerf): $1"
}

bad() {
    fail=$((fail + 1))
    echo "FAIL(kerf): $1"
}

expect_exit() {
    name=$1
    want=$2
    got=$3
    if [ "$got" = "$want" ]; then ok "$name"; else bad "$name（退出码 $got，期望 $want）"; fi
}

expect_has() {
    name=$1
    needle=$2
    file=$3
    if grep -q "$needle" "$file" 2>/dev/null; then ok "$name"; else bad "$name（输出缺 '$needle'）"; fi
}

"$ROOT/bootstrap.sh" >/dev/null 2>&1 || { echo "FAIL(kerf): 自举构建失败"; exit 1; }

WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT
cd "$WORK" || exit 1

# ---- new / init ----
"$KERF" new hello > out.txt 2>&1
expect_exit "new 退出码 0" 0 $?
[ -f hello/kerf.json ] && ok "new 生成清单" || bad "new 未生成清单"
[ -f hello/src/main.mortise ] && ok "new 生成入口" || bad "new 未生成入口"
expect_has "new 清单缺省 edition 1" '"edition": "1"' hello/kerf.json

mkdir plain
cd plain
"$KERF" init > ../init.txt 2>&1
expect_exit "init 退出码 0" 0 $?
[ -f kerf.json ] && ok "init 生成清单" || bad "init 未生成清单"
expect_has "init 清单缺省 edition 1" '"edition": "1"' kerf.json
cd ..

# ---- build / run / 增量 ----
cd hello
"$KERF" build > ../build1.txt 2>&1
expect_exit "build 退出码 0" 0 $?
[ -x build/kerf/dev/host/hello ] && ok "build 产出 ELF" || bad "build 未产出 ELF"
[ -f Kerf.lock ] && ok "build 生成锁文件" || bad "build 未生成锁文件"
expect_has "缺省 edition 锁文件记录 1" '"edition": "1"' Kerf.lock
[ -f build/kerf/dev/host/hash.txt ] && ok "build 写入哈希缓存" || bad "build 未写入哈希缓存"
"$KERF" run > ../run.txt 2>&1
expect_exit "run 退出码 0" 0 $?
expect_has "run 输出" "hello from hello" ../run.txt
"$KERF" build > ../build2.txt 2>&1
expect_exit "二次 build 退出码 0" 0 $?
if grep -q "编译" ../build2.txt; then bad "二次 build 重编（指纹失效）"; else ok "二次 build 跳过编译"; fi
printf '\n/* 指纹变化 */\n' >> src/main.mortise
"$KERF" build > ../build3.txt 2>&1
if grep -q "编译" ../build3.txt; then ok "源文件内容变化后重编"; else bad "源文件内容变化后未重编"; fi
"$KERF" check > ../check.txt 2>&1
expect_exit "check 退出码 0" 0 $?
expect_has "check 通过" "检查通过" ../check.txt
"$KERF" metadata > ../meta.txt 2>&1
expect_exit "metadata 退出码 0" 0 $?
expect_has "metadata 格式" "kerf-metadata/1" ../meta.txt
expect_has "metadata 锁状态" "\"lock\":" ../meta.txt
"$KERF" clean > /dev/null 2>&1
"$KERF" build --json > ../jsonbuild.txt 2>&1
expect_exit "--json build 退出码 0" 0 $?
expect_has "--json 单元开始" "unit-start" ../jsonbuild.txt
expect_has "--json 结束事件" "finished" ../jsonbuild.txt
"$KERF" doctor > ../doctor.txt 2>&1
expect_exit "doctor 退出码 0" 0 $?
expect_has "doctor 通过" "检查通过" ../doctor.txt
"$KERF" clean > ../clean.txt 2>&1
expect_exit "clean 退出码 0" 0 $?
[ -d build/kerf ] && bad "clean 未删除构建目录" || ok "clean 删除构建目录"

# ---- 语义错误：诊断带文件与行号 ----
cat > src/main.mortise <<'EOF'
package hello;

namespace main;

s32 main(char** args) {
    s32 x = "str";
    return x;
}
EOF
"$KERF" build > ../bad.txt 2>&1
expect_exit "语义错误退出码 1" 1 $?
expect_has "语义错误带文件" "src/main.mortise:" ../bad.txt

# ---- 清单错误 ----
cd ..
mkdir badman
cat > badman/kerf.json <<'EOF'
{
  "schema": 1,
  "package": { "name": "badman" },
  "targets": { "bin": [ { "name": "badman", "sources": ["src/main.mortise"] } ] },
  "unknownField": true
}
EOF
cd badman
"$KERF" build > ../badman.txt 2>&1
expect_exit "未知字段退出码 2" 2 $?
expect_has "未知字段报错" "未知字段" ../badman.txt
cd ..

# ---- 依赖：path 依赖构建与运行 ----
mkdir dep
cd dep
mkdir -p greet/src app/src
cat > greet/kerf.json <<'EOF'
{
  "schema": 1,
  "package": { "name": "greet", "version": "0.1.0" },
  "targets": { "lib": [ { "name": "greet", "sources": ["src/greet.mortise"] } ] },
  "dependencies": {}
}
EOF
cat > greet/src/greet.mortise <<'EOF'
package greet;

namespace lib;

public char[] greeting() { return "来自依赖"; }
EOF
cat > app/kerf.json <<'EOF'
{
  "schema": 1,
  "package": { "name": "app", "version": "0.1.0" },
  "targets": { "bin": [ { "name": "app", "sources": ["src/main.mortise"] } ] },
  "dependencies": { "greet": { "path": "../greet" } }
}
EOF
cat > app/src/main.mortise <<'EOF'
package app;

namespace main;

import greet.lib::*;
import mortise.io.stdio::*;

s32 main(char** args) {
    println(greeting());
    return 0;
}
EOF
cd app
"$KERF" run > ../../dep.txt 2>&1
expect_exit "依赖项目 run 退出码 0" 0 $?
expect_has "依赖项目输出" "来自依赖" ../../dep.txt

# add：写入依赖条目
"$KERF" add greet --path ../greet > ../../add.txt 2>&1
expect_exit "add 退出码 0" 0 $?
expect_has "add 写入清单" "greet" kerf.json

# tree：依赖树
"$KERF" tree > ../../tree.txt 2>&1
expect_exit "tree 退出码 0" 0 $?
expect_has "tree 输出依赖名与版本" "greet 0.1.0" ../../tree.txt

# why：导入提供方
"$KERF" why greet.lib > ../../why.txt 2>&1
expect_exit "why 退出码 0" 0 $?
expect_has "why 输出提供方" "greet" ../../why.txt
"$KERF" tree --json > ../../tree.json 2>&1
expect_exit "tree --json 退出码 0" 0 $?
expect_has "tree --json 格式" "kerf-tree/1" ../../tree.json
"$KERF" why greet.lib --json > ../../why.json 2>&1
expect_exit "why --json 退出码 0" 0 $?
expect_has "why --json 格式" "kerf-why/1" ../../why.json
"$KERF" toolchain > ../../tc.txt 2>&1
expect_exit "toolchain 退出码 0" 0 $?
expect_has "toolchain 输出 mortisec" "^mortisec " ../../tc.txt
expect_has "toolchain 版本块含 1.0.0" "  mortisec 1.0.0" ../../tc.txt
expect_has "toolchain 版本块含 edition 1" "  edition 1" ../../tc.txt
expect_has "toolchain 输出哈希" "^工具链哈希 " ../../tc.txt
"$KERF" toolchain --json > ../../tc.json 2>&1
expect_has "toolchain --json 格式" "kerf-toolchain/1" ../../tc.json
KERF_MORTISEC=/nope/mortisec "$KERF" toolchain > ../../tcbad.txt 2>&1
expect_exit "工具链缺失退出码 2" 2 $?
expect_has "工具链缺失报错" "找不到 mortisec" ../../tcbad.txt
"$KERF" why nosuch.x > ../../whymiss.txt 2>&1
expect_exit "why 未命中退出码 3" 3 $?
expect_has "why 未命中报错" "未声明的依赖" ../../whymiss.txt
cd ../..

# ---- 未声明依赖 ----
cd dep/app
cat > kerf.json <<'EOF'
{
  "schema": 1,
  "package": { "name": "app", "version": "0.1.0" },
  "targets": { "bin": [ { "name": "app", "sources": ["src/main.mortise"] } ] },
  "dependencies": {}
}
EOF
"$KERF" build > ../../missing.txt 2>&1
expect_exit "未声明依赖退出码 3" 3 $?
expect_has "未声明依赖报错" "未声明的依赖" ../../missing.txt
cd ../..

# ---- 依赖环 ----
mkdir -p cyc/a/src cyc/b/src
cat > cyc/a/kerf.json <<'EOF'
{
  "schema": 1,
  "package": { "name": "ca" },
  "targets": { "lib": [ { "name": "ca", "sources": ["src/a.mortise"] } ] },
  "dependencies": { "cb": { "path": "../b" } }
}
EOF
cat > cyc/b/kerf.json <<'EOF'
{
  "schema": 1,
  "package": { "name": "cb" },
  "targets": { "lib": [ { "name": "cb", "sources": ["src/b.mortise"] } ] },
  "dependencies": { "ca": { "path": "../a" } }
}
EOF
printf 'package ca;\nnamespace x;\n' > cyc/a/src/a.mortise
printf 'package cb;\nnamespace y;\n' > cyc/b/src/b.mortise
cd cyc/a
"$KERF" build > ../../cycle.txt 2>&1
expect_exit "依赖环退出码 3" 3 $?
expect_has "依赖环报错" "依赖环" ../../cycle.txt
cd ../..

# ---- vendor：path 依赖复制与清单改写 ----
mkdir -p dep/app/src
cat > dep/app/kerf.json <<'EOF'
{
  "schema": 1,
  "package": { "name": "app", "version": "0.1.0" },
  "targets": { "bin": [ { "name": "app", "sources": ["src/main.mortise"] } ] },
  "dependencies": { "greet": { "path": "../greet" } }
}
EOF
cat > dep/app/src/main.mortise <<'EOF'
package app;

namespace main;

import greet.lib::*;
import mortise.io.stdio::*;

s32 main(char** args) {
    println(greeting());
    return 0;
}
EOF
cd dep/app
"$KERF" build > ../../vendor-pre.txt 2>&1
expect_exit "vendor 前构建退出码 0" 0 $?
"$KERF" vendor > ../../vendor-path.txt 2>&1
expect_exit "vendor（path 依赖）退出码 0" 0 $?
[ -f vendor/greet/kerf.json ] && ok "vendor 复制 path 依赖" || bad "vendor 未复制 path 依赖"
expect_has "vendor 改写清单为 path" '"path": "vendor/greet"' kerf.json
"$KERF" build --locked > ../../vendor-locked.txt 2>&1
expect_exit "vendor 后 --locked 退出码 2" 2 $?
expect_has "vendor 后锁文件过期" "锁文件不一致" ../../vendor-locked.txt
"$KERF" build > ../../vendor-build.txt 2>&1
expect_exit "vendor 后构建退出码 0" 0 $?
"$KERF" run > ../../vendor-run.txt 2>&1
expect_exit "vendor 后运行退出码 0" 0 $?
expect_has "vendor 后运行输出" "来自依赖" ../../vendor-run.txt
cp kerf.json ../../vendor-m1.json
"$KERF" vendor > /dev/null 2>&1
cmp -s kerf.json ../../vendor-m1.json && ok "vendor 重复执行清单不变" || bad "vendor 重复执行清单变化"
cd ../..

# ---- git 依赖：本地仓库、rev 固定与变更、离线复用、vendor ----
mkdir -p gitdep/repo/src gitdep/app/src
cat > gitdep/repo/kerf.json <<'EOF'
{
  "schema": 1,
  "package": { "name": "greet", "version": "0.1.0" },
  "targets": { "lib": [ { "name": "greet", "sources": ["src/greet.mortise"] } ] },
  "dependencies": {}
}
EOF
cat > gitdep/repo/src/greet.mortise <<'EOF'
package greet;

namespace lib;

public char[] greeting() { return "来自 git 依赖"; }
EOF
cd gitdep/repo
git init -q
git config user.email kerf@example.com
git config user.name kerf
git config commit.gpgsign false
git add -A
git -c commit.gpgsign=false commit -q --no-gpg-sign -m one
REV1=$(git rev-parse HEAD)
cd ..
cat > app/kerf.json <<EOF
{
  "schema": 1,
  "package": { "name": "gapp", "version": "0.1.0" },
  "targets": { "bin": [ { "name": "gapp", "sources": ["src/main.mortise"] } ] },
  "dependencies": { "greet": { "git": "../repo", "rev": "$REV1" } }
}
EOF
cat > app/src/main.mortise <<'EOF'
package gapp;

namespace main;

import greet.lib::*;
import mortise.io.stdio::*;

s32 main(char** args) {
    println(greeting());
    return 0;
}
EOF
cd app
"$KERF" run > ../../git-run.txt 2>&1
expect_exit "git 依赖 run 退出码 0" 0 $?
expect_has "git 依赖输出" "来自 git 依赖" ../../git-run.txt
if ls build/kerf/git/greet-*/.kerf-rev >/dev/null 2>&1; then ok "git 依赖写 .kerf-rev"; else bad "git 依赖未写 .kerf-rev"; fi
mv ../repo ../repo.offline
rm -rf build/kerf/dev
"$KERF" run > ../../git-offline.txt 2>&1
expect_exit "git 依赖离线复用退出码 0" 0 $?
expect_has "git 依赖离线复用输出" "来自 git 依赖" ../../git-offline.txt
mv ../repo.offline ../repo
cd ../repo
printf 'package greet;\n\nnamespace lib;\n\npublic char[] greeting() { return "来自新提交"; }\n' > src/greet.mortise
git add -A
git -c commit.gpgsign=false commit -q --no-gpg-sign -m two
cd ../app
"$KERF" run > ../../git-pinned.txt 2>&1
expect_exit "rev 固定时 run 退出码 0" 0 $?
expect_has "rev 固定不随新提交变化" "来自 git 依赖" ../../git-pinned.txt
REV2=$(cd ../repo && git rev-parse HEAD)
sed "s/$REV1/$REV2/" kerf.json > kerf.tmp
mv kerf.tmp kerf.json
"$KERF" run > ../../git-rev2.txt 2>&1
expect_exit "rev 变更后 run 退出码 0" 0 $?
expect_has "rev 变更后取新提交" "来自新提交" ../../git-rev2.txt
"$KERF" vendor > ../../git-vendor.txt 2>&1
expect_exit "git 依赖 vendor 退出码 0" 0 $?
[ -f vendor/greet/kerf.json ] && ok "vendor 复制 git 依赖" || bad "vendor 未复制 git 依赖"
expect_has "vendor 改写 git 条目" '"path": "vendor/greet"' kerf.json
if [ -d vendor/greet/.git ]; then bad "vendor 复制了 .git"; else ok "vendor 跳过 .git"; fi
"$KERF" build > ../../git-vendor-build.txt 2>&1
expect_exit "vendor 后 git 项目构建退出码 0" 0 $?
"$KERF" run > ../../git-vendor-run.txt 2>&1
expect_exit "vendor 后 git 项目运行退出码 0" 0 $?
expect_has "vendor 后 git 项目输出" "来自新提交" ../../git-vendor-run.txt
cd ../..

# ---- git 依赖取用失败 ----
mkdir -p gitbad/src
cat > gitbad/kerf.json <<'EOF'
{
  "schema": 1,
  "package": { "name": "gbad", "version": "0.1.0" },
  "targets": { "bin": [ { "name": "gbad", "sources": ["src/main.mortise"] } ] },
  "dependencies": { "gone": { "git": "../no-such-repo", "rev": "0123456789abcdef0123456789abcdef01234567" } }
}
EOF
cat > gitbad/src/main.mortise <<'EOF'
package gbad;

namespace main;

s32 main(char** args) { return 0; }
EOF
cd gitbad
"$KERF" build > ../gitbad.txt 2>&1
expect_exit "git 取用失败退出码 3" 3 $?
expect_has "git 取用失败报错" "依赖取用失败" ../gitbad.txt
cd ..

# ---- 多 bin 目标：并行调度 ----
mkdir -p multi/src
cat > multi/kerf.json <<'EOF'
{
  "schema": 1,
  "package": { "name": "kmulti", "version": "0.1.0" },
  "build": { "target": "host", "gc": true },
  "targets": { "bin": [
    { "name": "a", "sources": ["src/a.mortise"] },
    { "name": "b", "sources": ["src/b.mortise"] }
  ] },
  "dependencies": {}
}
EOF
cat > multi/src/a.mortise <<'EOF'
package kmulti;
namespace binA;
import mortise.io.stdio::*;
s32 main(char** args) { println("A"); return 0; }
EOF
cat > multi/src/b.mortise <<'EOF'
package kmulti;
namespace binB;
import mortise.io.stdio::*;
s32 main(char** args) { println("B"); return 0; }
EOF
cd multi
"$KERF" build -j 2 > ../multi.txt 2>&1
expect_exit "多 bin 构建退出码 0" 0 $?
[ -x build/kerf/dev/host/a ] && [ -x build/kerf/dev/host/b ] && ok "多 bin 产出两个 ELF" || bad "多 bin 产物缺失"
"$KERF" run > ../multirun.txt 2>&1
expect_exit "多 bin run 退出码 0" 0 $?
expect_has "多 bin run 取第一个目标" "A" ../multirun.txt
cd ..

# ---- workspace：成员构建、-p 选择与锁文件 ----
mkdir -p ws/app/src ws/lib/src ws/tool/src
cat > ws/kerf.json <<'EOF'
{ "schema": 1, "workspace": { "members": ["app", "lib", "tool"] } }
EOF
cat > ws/lib/kerf.json <<'EOF'
{
  "schema": 1,
  "package": { "name": "wslib", "version": "0.1.0" },
  "targets": { "lib": [ { "name": "wslib", "sources": ["src/lib.mortise"] } ] },
  "dependencies": {}
}
EOF
cat > ws/lib/src/lib.mortise <<'EOF'
package wslib;

namespace lib;

public char[] tag() { return "来自 lib"; }
EOF
cat > ws/app/kerf.json <<'EOF'
{
  "schema": 1,
  "package": { "name": "wsapp", "version": "0.1.0" },
  "targets": { "bin": [ { "name": "wsapp", "sources": ["src/main.mortise"] } ] },
  "dependencies": { "wslib": { "path": "../lib" } }
}
EOF
cat > ws/app/src/main.mortise <<'EOF'
package wsapp;

namespace main;

import wslib.lib::*;
import mortise.io.stdio::*;

s32 main(char** args) {
    println(tag());
    return 0;
}
EOF
cat > ws/tool/kerf.json <<'EOF'
{
  "schema": 1,
  "package": { "name": "tool", "version": "0.2.0" },
  "targets": { "bin": [ { "name": "tool", "sources": ["src/main.mortise"] } ] },
  "dependencies": {}
}
EOF
cat > ws/tool/src/main.mortise <<'EOF'
package tool;

namespace main;

import mortise.io.stdio::*;

s32 main(char** args) { println("tool"); return 0; }
EOF
cd ws
"$KERF" build > ../ws.txt 2>&1
expect_exit "workspace 构建退出码 0" 0 $?
[ -x build/kerf/app/dev/host/wsapp ] && ok "workspace 成员 app 产物" || bad "workspace 成员 app 产物缺失"
[ -x build/kerf/tool/dev/host/tool ] && ok "workspace 成员 tool 产物" || bad "workspace 成员 tool 产物缺失"
[ -f Kerf.lock ] && ok "workspace 生成锁文件" || bad "workspace 未生成锁文件"
expect_has "锁文件格式" "kerf-lock/2" Kerf.lock
expect_has "锁文件成员摘要" "sourceDigest" Kerf.lock
expect_has "锁文件工具链" "\"toolchain\":" Kerf.lock
expect_has "锁文件工具链 abi" "\"abi\":" Kerf.lock
expect_has "锁文件工具链 commit" "\"commit\":" Kerf.lock
expect_has "锁文件标准库" "\"stdlib\":" Kerf.lock
./build/kerf/app/dev/host/wsapp > ../wsrun.txt 2>&1
expect_exit "workspace 成员运行退出码 0" 0 $?
expect_has "workspace 成员路径依赖" "来自 lib" ../wsrun.txt
"$KERF" metadata > ../wsmeta.txt 2>&1
expect_exit "workspace metadata 退出码 0" 0 $?
expect_has "metadata workspace 成员" "\"workspace\":" ../wsmeta.txt
expect_has "metadata 锁状态" "\"status\":\"match\"" ../wsmeta.txt
sed -n '/"members"/,$p' Kerf.lock > ../lock-members-a.txt
"$KERF" build > ../ws-again.txt 2>&1
expect_exit "workspace 二次构建退出码 0" 0 $?
sed -n '/"members"/,$p' Kerf.lock > ../lock-members-b.txt
cmp -s ../lock-members-a.txt ../lock-members-b.txt && ok "锁文件成员段未变（二次构建）" || bad "锁文件成员段变化（二次构建）"
"$KERF" clean > /dev/null 2>&1
"$KERF" build -p app > ../wsp.txt 2>&1
expect_exit "workspace -p 退出码 0" 0 $?
[ -x build/kerf/app/dev/host/wsapp ] && ok "workspace -p 构建选中成员" || bad "workspace -p 未构建选中成员"
if [ -e build/kerf/tool ]; then bad "workspace -p 构建了非选中成员"; else ok "workspace -p 跳过非选中成员"; fi
"$KERF" build -p nope > ../wsbad.txt 2>&1
expect_exit "workspace 未知成员退出码 2" 2 $?
expect_has "workspace 未知成员报错" "未知成员" ../wsbad.txt

# workspace 根的 tree：逐成员
"$KERF" tree > ../wstree.txt 2>&1
expect_exit "workspace tree 退出码 0" 0 $?
expect_has "workspace tree 列出成员" "wsapp 0.1.0" ../wstree.txt
cp Kerf.lock ../lock-base.json
printf '\n/* 源摘要变化 */\n' >> app/src/main.mortise
"$KERF" metadata > ../wsmeta2.txt 2>&1
expect_has "metadata 锁状态 stale" "\"status\":\"stale\"" ../wsmeta2.txt
"$KERF" build > ../lockupd.txt 2>&1
expect_exit "源变化构建退出码 0" 0 $?
expect_has "锁文件更新提示" "Kerf.lock 更新" ../lockupd.txt
cmp -s Kerf.lock ../lock-base.json && bad "锁文件未随源变化更新" || ok "锁文件随源变化更新"
cp Kerf.lock ../lock-now.json
printf '\n/* 再次变化 */\n' >> app/src/main.mortise
"$KERF" build --locked > ../lockfail.txt 2>&1
expect_exit "--locked 源变化退出码 2" 2 $?
expect_has "--locked 源变化报错" "锁文件不一致" ../lockfail.txt
cmp -s Kerf.lock ../lock-now.json && ok "--locked 不写锁文件" || bad "--locked 写入了锁文件"
"$KERF" build > /dev/null 2>&1
"$KERF" build --locked > ../lockedok.txt 2>&1
expect_exit "--locked 一致退出码 0" 0 $?
rm -f Kerf.lock
"$KERF" build --locked > ../lockmiss.txt 2>&1
expect_exit "--locked 锁缺失退出码 2" 2 $?
expect_has "--locked 锁缺失报错" "锁文件缺失" ../lockmiss.txt
if [ -f Kerf.lock ]; then bad "--locked 锁缺失仍写文件"; else ok "--locked 锁缺失不写文件"; fi
cd ..

# ---- test：用例发现、stdin/stdout、期望退出码 ----
mkdir -p tsuite/src tsuite/tests
cat > tsuite/kerf.json <<'EOF'
{
  "schema": 1,
  "package": { "name": "tsuite", "version": "0.1.0" },
  "build": { "target": "host", "gc": true },
  "targets": {
    "bin": [ { "name": "app", "sources": ["src/main.mortise"] } ],
    "lib": [ { "name": "core", "sources": ["src/core.mortise"] } ]
  },
  "dependencies": {}
}
EOF
cat > tsuite/src/core.mortise <<'EOF'
package tsuite;

namespace core;

public s32 add(s32 a, s32 b) { return a + b; }
EOF
cat > tsuite/src/main.mortise <<'EOF'
package tsuite;

namespace appmain;

import tsuite.core::*;
import mortise.io.stdio::*;

s32 main(char** args) {
    println(add(1, 2));
    return 0;
}
EOF
cat > tsuite/tests/add.mortise <<'EOF'
package tsuite.t;

namespace addtest;

import tsuite.core::*;

s32 main(char** args) {
    if (add(2, 3) != 5) return 1;
    return 0;
}
EOF
printf '0\n' > tsuite/tests/add.mortise.exit
cat > tsuite/tests/want7.mortise <<'EOF'
package tsuite.t;

namespace want7;

s32 main(char** args) { return 7; }
EOF
printf '7\n' > tsuite/tests/want7.mortise.exit
cat > tsuite/tests/print.mortise <<'EOF'
package tsuite.t;

namespace printtest;

import mortise.io.stdio::*;

s32 main(char** args) {
    println("hi");
    return 0;
}
EOF
printf 'hi\n' > tsuite/tests/print.mortise.out
cat > tsuite/tests/stdin.mortise <<'EOF'
package tsuite.t;

namespace stdintest;

import mortise.io.stdio::*;

s32 main(char** args) {
    char[] buf = new char[64];
    s32 n = readLine(buf);
    if (n <= 0) return 1;
    s32 i = 0;
    while (i < n) { print(buf[i]); i = i + 1; }
    newline();
    return 0;
}
EOF
printf 'hello\n' > tsuite/tests/stdin.mortise.in
printf 'hello\n' > tsuite/tests/stdin.mortise.out
cd tsuite
"$KERF" test > ../tsuite.txt 2>&1
expect_exit "test 全部通过退出码 0" 0 $?
expect_has "test 统计" "测试 4/4 通过" ../tsuite.txt
cat > tests/fail.mortise <<'EOF'
package tsuite.t;

namespace failtest;

s32 main(char** args) { return 3; }
EOF
printf '0\n' > tests/fail.mortise.exit
"$KERF" test > ../tfail.txt 2>&1
expect_exit "test 有用例失败退出码 1" 1 $?
expect_has "test 报出用例名" "tests/fail" ../tfail.txt
expect_has "test 报出期望退出码" "退出码 3" ../tfail.txt
cd ..

# ---- 三级依赖链：base(lib) ← mid(lib) ← app(bin) ----
mkdir -p chain/base/src chain/mid/src chain/app/src
cat > chain/base/kerf.json <<'EOF'
{
  "schema": 1,
  "package": { "name": "kbase", "version": "0.1.0" },
  "targets": { "lib": [ { "name": "kbase", "sources": ["src/base.mortise"] } ] },
  "dependencies": {}
}
EOF
cat > chain/base/src/base.mortise <<'EOF'
package kbase;

namespace blib;

public char[] fromBase() { return "来自 base"; }
EOF
cat > chain/mid/kerf.json <<'EOF'
{
  "schema": 1,
  "package": { "name": "kmid", "version": "0.1.0" },
  "targets": { "lib": [ { "name": "kmid", "sources": ["src/mid.mortise"] } ] },
  "dependencies": { "kbase": { "path": "../base" } }
}
EOF
cat > chain/mid/src/mid.mortise <<'EOF'
package kmid;

namespace mlib;

import kbase.blib::*;

public char[] fromMid() { return fromBase(); }
EOF
cat > chain/app/kerf.json <<'EOF'
{
  "schema": 1,
  "package": { "name": "kapp", "version": "0.1.0" },
  "targets": { "bin": [ { "name": "kapp", "sources": ["src/main.mortise"] } ] },
  "dependencies": { "kmid": { "path": "../mid" } }
}
EOF
cat > chain/app/src/main.mortise <<'EOF'
package kapp;

namespace main;

import kmid.mlib::*;
import mortise.io.stdio::*;

s32 main(char** args) {
    println(fromMid());
    return 0;
}
EOF
cd chain/app
"$KERF" build > ../../chain-build.txt 2>&1
expect_exit "三级依赖链 build 退出码 0" 0 $?
"$KERF" run > ../../chain-run.txt 2>&1
expect_exit "三级依赖链 run 退出码 0" 0 $?
expect_has "三级依赖链输出" "来自 base" ../../chain-run.txt
cd ../..

# ---- 构建目录被占用：build 是文件 ----
mkdir -p badb/src
cat > badb/kerf.json <<'EOF'
{
  "schema": 1,
  "package": { "name": "badb", "version": "0.1.0" },
  "targets": { "bin": [ { "name": "badb", "sources": ["src/main.mortise"] } ] },
  "dependencies": {}
}
EOF
printf 'package badb;\nnamespace main;\ns32 main() { return 0; }\n' > badb/src/main.mortise
touch badb/build
cd badb
"$KERF" build > ../badb.txt 2>&1
expect_exit "构建目录不可写退出码 2" 2 $?
expect_has "构建目录不可写报错" "构建目录不可写" ../badb.txt
cd ..

# ---- profiles：清单覆盖与未知名字 ----
mkdir -p prof/src
cat > prof/kerf.json <<'EOF'
{
  "schema": 1,
  "package": { "name": "prof", "version": "0.1.0" },
  "build": { "target": "host", "gc": true, "warnings": false },
  "profiles": { "size": { "opt": true, "debug": false, "boundsCheck": false } },
  "targets": { "bin": [ { "name": "prof", "sources": ["src/main.mortise"] } ] },
  "dependencies": {}
}
EOF
printf 'package prof;\nnamespace main;\ns32 main() { return 0; }\n' > prof/src/main.mortise
cd prof
"$KERF" build --profile size > ../prof.txt 2>&1
expect_exit "profile size 构建退出码 0" 0 $?
[ -x build/kerf/size/host/prof ] && ok "profile size 产物目录" || bad "profile size 产物缺失"
"$KERF" build --profile nope > ../profbad.txt 2>&1
expect_exit "未知 profile 退出码 2" 2 $?
expect_has "未知 profile 报错" "未知 profile" ../profbad.txt
cd ..

# ---- tasks：可执行文件 + 参数数组，不经 shell ----
mkdir -p taskp/src taskp/tools
cat > taskp/kerf.json <<'EOF'
{
  "schema": 1,
  "package": { "name": "taskp", "version": "0.1.0" },
  "tasks": { "hello": { "bin": "tools/hello.sh", "args": ["a b", "$HOME"] } },
  "targets": { "bin": [ { "name": "taskp", "sources": ["src/main.mortise"] } ] },
  "dependencies": {}
}
EOF
printf '#!/bin/sh\nprintf "%%s\\n" "$#" "$1" "$2" "$3"\nexit 7\n' > taskp/tools/hello.sh
chmod +x taskp/tools/hello.sh
printf 'package taskp;\nnamespace main;\ns32 main() { return 0; }\n' > taskp/src/main.mortise
cd taskp
"$KERF" task hello -- z > ../task.txt 2>&1
expect_exit "task 退出码透传" 7 $?
expect_has "task 参数数组不经 shell" '^a b$' ../task.txt
expect_has "task 参数不展开变量" '^\$HOME$' ../task.txt
expect_has "task 透传 -- 之后的参数" '^z$' ../task.txt
"$KERF" task nope > ../taskbad.txt 2>&1
expect_exit "未知任务退出码 2" 2 $?
expect_has "未知任务报错" "未知任务" ../taskbad.txt
cd ..

# ---- 用法错误 ----
"$KERF" unknown > unknown.txt 2>&1
expect_exit "未知命令退出码 2" 2 $?
expect_has "未知命令报错" "未知命令" unknown.txt

# ---- 自举：kerf 构建自身 ----
cd "$ROOT"
rm -rf build/kerf/dev
"$KERF" build > "$WORK/self.txt" 2>&1
expect_exit "自举构建退出码 0" 0 $?
if [ -x build/kerf/dev/host/kerf ]; then ok "自举产物存在"; else bad "自举产物缺失"; fi
if ./build/kerf/dev/host/kerf version > "$WORK/selfver.txt" 2>&1; then ok "自举产物可运行"; else bad "自举产物不可运行"; fi
cd "$WORK"

# ---- edition：清单传给 mortisec，锁文件记录 ----
mkdir -p ed/src
cat > ed/kerf.json <<'EOF'
{ "schema": 1, "package": { "name": "ed", "version": "0.1.0", "edition": "1" }, "targets": { "bin": [ { "name": "ed", "sources": ["src/main.mortise"] } ] }, "dependencies": {} }
EOF
printf 'package ed;\nnamespace main;\ns32 main() { return 0; }\n' > ed/src/main.mortise
cd ed
"$KERF" build > ../ed.txt 2>&1
expect_exit "edition 1 构建退出码 0" 0 $?
expect_has "锁文件记录 edition 1" '"edition": "1"' Kerf.lock
sed -i 's/"edition": "1"/"edition": "2099"/' kerf.json
"$KERF" check > ../edbad.txt 2>&1
expect_exit "未知 edition 退出码 1" 1 $?
expect_has "未知 edition 报错" "unknown edition '2099'" ../edbad.txt
expect_has "未知 edition 报错 supported 1" "(supported: 1)" ../edbad.txt
cd ..
mkdir -p edalias/src
cat > edalias/kerf.json <<'EOF'
{ "schema": 1, "package": { "name": "edalias", "version": "0.1.0", "edition": "2026" }, "targets": { "bin": [ { "name": "edalias", "sources": ["src/main.mortise"] } ] }, "dependencies": {} }
EOF
printf 'package edalias;\nnamespace main;\ns32 main() { return 0; }\n' > edalias/src/main.mortise
cd edalias
"$KERF" build > ../eda.txt 2>&1
expect_exit "edition 2026 别名构建退出码 0" 0 $?
expect_has "别名构建锁文件记录 edition 2026" '"edition": "2026"' Kerf.lock
sed -n '/"toolchain"/,/}/p' Kerf.lock > ../edat.txt
expect_has "别名构建工具链 edition 为默认 1" '"edition": "1"' ../edat.txt
cd ..

# ---- 发行包布局：kerf 从自身位置找工具链（环境变量不设） ----
mkdir -p bundle/bin bundle/lib/kerf/stdlib
cp "$KERF" bundle/bin/kerf
cp "$KERF_MORTISEC" bundle/lib/kerf/mortisec
cp -R "$KERF_STDLIB" bundle/lib/kerf/stdlib/mortise
env -u KERF_MORTISEC -u KERF_STDLIB bundle/bin/kerf version > ver.txt 2>&1
expect_exit "发行包布局 version 退出码 0" 0 $?
expect_has "发行包布局 version 输出" "kerf 0.1.0" ver.txt
mkdir -p bh/src
cat > bh/kerf.json <<'EOF'
{ "schema": 1, "package": { "name": "bh", "version": "0.1.0" }, "targets": { "bin": [ { "name": "bh", "sources": ["src/main.mortise"] } ] }, "dependencies": {} }
EOF
printf 'package bh;\nnamespace main;\nimport mortise.io.stdio::*;\ns32 main() { println("hello bundle"); return 0; }\n' > bh/src/main.mortise
cd "$WORK/bh"
env -u KERF_MORTISEC -u KERF_STDLIB ../bundle/bin/kerf build > ../bundlebuild.txt 2>&1
expect_exit "发行包布局 build 退出码 0" 0 $?
env -u KERF_MORTISEC -u KERF_STDLIB ../bundle/bin/kerf run > ../bundlerun.txt 2>&1
expect_has "发行包布局 run 输出" "hello bundle" ../bundlerun.txt
cd "$WORK"

echo "----"
echo "kerf 端到端：$pass PASS / $fail FAIL"
[ "$fail" = 0 ] || exit 1
exit 0
