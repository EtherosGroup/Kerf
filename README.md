<p align="center"><img src="design/logo/kerf-logo-logotype.png" width="320" alt="Kerf"></p>

# Kerf

Mortise 项目的构建驱动：清单解析、依赖图、并行调用 `mortisec`、指纹增量、workspace、锁文件、诊断渲染

状态：v0.2（workspace、Kerf.lock、path / git 依赖、vendor、host 目标、bin 目标）
实现语言：Mortise；编译器 = 仓库外的 `mortisec`

## 构建

```sh
./bootstrap.sh                 # 用 mortisec 直接编出 build/bin/kerf
```

`bootstrap.sh` 定位工具链的顺序：`KERF_MORTISEC` / `KERF_STDLIB` 环境变量 → `../mortise/compiler/build/mortisec` 与 `../mortise/stdlib/mortise`

## 命令

| 命令 | 行为 |
| --- | --- |
| `kerf new <名字>` | 生成 bin 项目骨架（清单 + src/main.mortise + .gitignore） |
| `kerf init` | 当前目录生成清单与 src/（已存在则报错） |
| `kerf build` | 构建全部 bin 目标；workspace 根构建全部成员；`-p` 选包或成员 |
| `kerf run [参数...]` | 构建后运行 bin，退出码透传（信号 → 128+signo） |
| `kerf check` | 只跑 `mortisec --check --diagnostics-json` |
| `kerf test` | 编译并运行 `tests/**/*.mortise`；期望值见下 |
| `kerf clean` | 删除 build/kerf |
| `kerf doctor` | 检查清单、工具链、标准库、构建目录、依赖 |
| `kerf metadata` | 输出项目图 JSON（`kerf-metadata/1`），含锁状态 |
| `kerf tree` | 输出依赖树（包名 + 版本，重复出现的依赖标 `*`）；workspace 根逐成员打印；`--json` 输出 `kerf-tree/1`（完整展开） |
| `kerf why <导入路径>` | 查 import 的提供方（含传递依赖）；未命中退出码 3；`--json` 输出 `kerf-why/1` |
| `kerf task <名> [参数...]` | 执行清单 `tasks` 声明的可执行文件（`bin` 相对包根 + `args` 数组，不经 shell）；`--` 之后追加参数；退出码透传（信号 128+signo） |
| `kerf toolchain` | 打印解析后的工具链：mortisec 路径、版本块（版本/abi/edition/commit/target）、工具链哈希、标准库路径与哈希；`--json` 输出 `kerf-toolchain/1` |
| `kerf vendor` | 依赖源码树复制到 `vendor/<名称>/`，清单条目改写为 path |
| `kerf add <依赖> --path <目录>` | 写入 path 依赖 |

全局选项：`--manifest-path` `-j <并发>` `-p <包|成员>` `--target <host|tenon>` `--profile <dev|release|清单 profiles 键>` `--locked` `--json` `--verbose` `--quiet`

退出码：0 成功 / 1 构建失败 / 2 用法或清单错误 / 3 依赖解析错误

## 清单

单包：

```json
{
  "schema": 1,
  "package": { "name": "hello", "version": "0.1.0", "edition": "1", "license": "Apache-2.0" },
  "build": { "target": "host", "opt": true, "gc": true, "debug": false, "boundsCheck": false, "warnings": true },
  "targets": {
    "bin": [ { "name": "hello", "sources": ["src/main.mortise"] } ],
    "lib": []
  },
  "dependencies": { "greet": { "path": "../greet" } }
}
```

git 依赖（`rev` / `branch` / `tag` 三选一，缺省取远端默认分支；本地路径按清单目录解析）：

```json
{
  "dependencies": {
    "greet": { "git": "https://example.com/greet.git", "tag": "v0.2.0" },
    "tool": { "git": "../tool", "rev": "3f2a1c9e8b7d6a5f4e3d2c1b0a99887766554433" }
  }
}
```

tasks（名字 → 可执行文件 + 参数数组；路径相对包根；不经 shell）：

```json
{
  "tasks": {
    "lint": { "bin": "tools/lint", "args": ["--check", "src"] }
  }
}
```

profiles（码生选项覆盖；未写的项沿用 `build`；内置 `dev` 与 `release`，同名键覆盖内置）：

```json
{
  "profiles": {
    "size": { "opt": true, "debug": false, "boundsCheck": false }
  }
}
```

workspace 根：

```json
{
  "schema": 1,
  "workspace": { "members": ["app", "lib"] }
}
```

规则：

- `schema` 必须是 1；未知字段报错
- `package.edition` 是字符串字段，取语言 edition 整数（缺省 `1`；旧别名 `2026` 等价 `1`），构建与检查时透传给 `mortisec --edition`；`Kerf.lock` 记录该值，变化视为锁文件过期
- `targets.bin` 的源文件必须含 `main`；`targets.lib` 不得含 `main`
- `dependencies` 的键 = 依赖包名，值取 `path` 或 `git` 之一：`path` 是相对当前清单目录的目录；`git` 是仓库地址或本地路径，可带 `rev` / `branch` / `tag`
- git 依赖取用到 `<包根>/build/kerf/git/<名称>-<短 rev>/`，目录内 `.kerf-rev` 记录完整修订；`<名称>.index` 记录地址与引用，命中即复用（离线可用）
- 依赖包不得含 bin 目标；依赖环、包名冲突都是依赖解析错误
- 缺省值集中在 `src/manifest.mortise`：target=host、opt=true、gc=true、debug/boundsCheck/warnings=false
- `profiles` 的键是 `--profile` 可用值；`dev` / `release` 之外的名字必须在此声明，未知名字报 `错误：构建：未知 profile：<值>`（退出码 2）
- `tasks` 的 `bin` 必填且非空，`args` 可省略；未知任务报 `错误：未知任务：<值>`（退出码 2），参数不展开、不经 shell
- `workspace.members` 是相对根清单目录的成员目录，每项含自己的 `kerf.json`
- workspace 根可以没有 `package` 与 `targets`；有 `targets` 时也不参与构建
- 成员不能是 workspace 根；成员之间仍用 `dependencies` 的 path 依赖

## 构建流程

单包：

1 读清单并校验
2 递归加载依赖，构成包图（拒绝环与包名冲突）；git 依赖先取用到 build/kerf/git/，失败报「依赖取用失败」退出码 3
3 扫描 import：`mortise.*` 视为标准库提供，其它前缀必须命中本包或某个依赖包名
4 组织单元：本包目标源文件 + 全部依赖源文件（v0.2 是整包源码合并，`mortisec --elf` 单单元直出 ELF）
5 `mortisec --check --diagnostics-json` 语义检查；有错误直接输出
6 计算指纹，命中则跳过编译
7 按 `-j` 并行执行 `mortisec --elf`，每个单元一组 stdout/stderr 日志
8 输出摘要；失败时回放日志

workspace 根：

1 按 `workspace.members` 逐个加载成员清单、依赖图与 import 检查
2 `-p` 按成员路径、成员目录名或包名筛选；未命中报未知成员，退出码 2
3 逐成员执行单包流程；产物与日志在 `build/kerf/<成员>/<profile>/<target>/`
4 全部选中成员成功后写根 `Kerf.lock`

## 锁文件

`kerf build` 成功后写 `<包根>/Kerf.lock`；workspace 根写根目录，记录全部成员。

```json
{
  "format": "kerf-lock/2",
  "toolchain": {
    "name": "mortisec",
    "version": "1.0.0",
    "abi": 5,
    "edition": "1",
    "commit": "d0c30c1",
    "target": "host x86_64 little-endian",
    "sha256": "<mortisec 二进制 SHA-256>"
  },
  "edition": "1",
  "stdlib": {
    "path": "<标准库目录>",
    "sha256": "<目录树 SHA-256>"
  },
  "members": [
    { "name": "app", "version": "0.1.0", "sourceDigest": "<源码联合哈希>" }
  ]
}
```

| 字段 | 含义 |
| --- | --- |
| `toolchain.name` / `version` | `mortisec --version` 首行的名字与版本号 |
| `toolchain.abi` / `edition` / `commit` / `target` | `--version` 的 abi / edition / commit / target 各行 |
| `toolchain.sha256` | mortisec 二进制 SHA-256 |
| `edition` | 项目清单的 `package.edition` |
| `stdlib.sha256` | 标准库目录树 SHA-256 |
| `members[].sourceDigest` | 成员源码与依赖源码的路径 + 内容联合哈希 |

读取 `kerf-lock/1` 旧锁时只按 `toolchain.sha256` 与其余字段比较；锁文件在下一次重写时升级为 `kerf-lock/2`。

行为：

- 无锁文件：构建成功后写入
- 锁文件与当前工具链、标准库、成员集合、源摘要一致：不写
- 任一变化：构建成功后重写，stderr 一行 `Kerf.lock 更新：<变化>`
- `--locked`：锁缺失、损坏或不一致时报错退出码 2，不写
- 构建失败不写锁文件
- `kerf metadata` 的 `lock.status`：`match` / `missing` / `stale` / `invalid` / `unknown`

## 测试

用例来自 `<包根>/tests` 下的 `*.mortise`（排除已声明的目标源文件）；每个用例的编译单元 = 用例文件 + 本包 lib 目标源文件 + 全部依赖源文件

| 文件 | 作用 |
| --- | --- |
| `<用例>.exit` | 期望退出码，缺省 0 |
| `<用例>.out` | 期望 stdout，逐字节比对 |
| `<用例>.in` | 标准输入 |

产物与日志写 `build/kerf/test/`；失败回放 stdout 与 stderr；`-j` 控制编译与运行的并发

## 指纹

输入：`mortisec --version` 全文、mortisec 二进制 SHA-256、标准库目录树 SHA-256、target / profile / 码生选项、源文件内容 SHA-256（按路径排序）、编译参数

产物：`build/kerf/<profile>/<target>/<单元>.json` 记录指纹、产物路径与源文件清单；workspace 成员在 `build/kerf/<成员>/` 下；指纹一致且产物存在 → 跳过

源文件哈希缓存：`build/kerf/<profile>/<target>/hash.txt` 按「路径 + mtime(ms) + 大小」记内容 SHA-256，命中时不再重读文件；内容变化（mtime 或大小变）后重新计算

## 目录

```
bootstrap.sh      首次构建（产物 build/bin/kerf）
kerf.json         Kerf 自己的清单
src/main.mortise  入口与命令实现
src/cli.mortise   参数解析
src/text.mortise  字符串、路径、Text
src/fsutil.mortise 目录遍历、哈希、可执行文件查找
src/jdoc.mortise  jsondom 薄封装
src/manifest.mortise 清单加载与校验（含 workspace 成员）
src/graph.mortise 依赖图与 import 检查
src/gitdep.mortise git 依赖取用与复用
src/vendor.mortise 依赖复制与清单改写
src/workspace.mortise workspace 成员加载与选择
src/lockfile.mortise  Kerf.lock 读写与一致性比较
src/plan.mortise  构建单元、命令行、指纹
src/exec.mortise  任务调度与构建锁
src/diag.mortise  诊断渲染
src/tcase.mortise 测试用例发现、编译、运行与比对
tests/run.sh      端到端回归
design/logo/      标志、字标与 social preview（见 design/logo/README.md）
```

## 限制（v0.2）

- workspace 根只支持 `build` / `metadata` / `tree` / `doctor` / `clean`；`check` / `test` / `run` / `why` 在根上直接报错，需进成员目录
- workspace 根的 `targets` 不参与构建
- 成员清单必须全部可加载；`-p` 只影响编译范围，不影响校验范围
- 锁文件记录工具链、标准库、成员集合与源摘要；target / profile / 码生选项不参与
- 锁文件的源摘要与标准库路径含绝对路径，换目录或换机器后不保证一致
- 依赖只有 path 与 git 两种来源；registry 未实现
- git 依赖按 rev 变化整目录重新 clone，不在旧 checkout 上 fetch；旧目录留在 build/kerf/git/ 下
- git 依赖的 checkout 在 build/kerf/ 内，`kerf clean` 会一并删除，离线复用随之中断
- `kerf vendor` 只复制直接依赖，不改写被复制依赖自己的清单
- vendor 跳过 `.git` 目录与顶层 `build` 目录
- 只有 host 目标；tenon 目标仅透传 `--target`
- 整包源码合并：依赖不走 `--obj` 分离编译，无外部 `ld`
- 每个单元全量编译；增量只到「整单元跳过」粒度
- 并发 kerf 由 `build/kerf/lock` 拒绝；workspace 使用根锁；跨机器/跨用户不适用
- `--json` 事件流只有 diagnostic / unit-start / unit-finish / finished 四类

## 回归

```sh
./tests/run.sh     # 163 条端到端断言（含 git 依赖、vendor、依赖树与 why）
```

## 安装与发行包

发行物由 GitHub Releases 提供：`kerf-<版本>-linux-x86_64.tar.gz`，内含 kerf、mortisec 与标准库，解压即用

```
kerf-<版本>-linux-x86_64/
  bin/kerf
  lib/kerf/mortisec
  lib/kerf/stdlib/mortise/
  LICENSE  NOTICE  README.md
```

工具链查找顺序（mortisec 与标准库各自按同一顺序）：

1. 环境变量 `KERF_MORTISEC` / `KERF_STDLIB`
2. 可执行文件旁的发行包布局：`bin/kerf` → `../lib/kerf/mortisec`、`../lib/kerf/stdlib/mortise`
3. `PATH` 中的 `mortisec`；标准库先看 mortisec 同目录的 `stdlib/mortise`，再看 mortise 仓库布局
4. 开发布局：`../mortise/compiler/build/mortisec` 与 `../mortise/stdlib/mortise`

发布流程：

- 版本号写在 `src/version.mortise`；打 tag `v0.x.y` 并推送，`Release` 工作流检出 Mortise（`MORTISE_REF` 仓库变量，缺省 `master`）、构建 mortisec、跑 `tests/run.sh`、打包并上传 Release 与 `SHA256SUMS`
- 本地打包：`./scripts/package.sh`（默认取 `../mortise` 的 mortisec 与标准库，输出到 `dist/`）

暂不发布 npm；deb/rpm 由同一发行包派生，后续再加

## 标志

`design/logo/` 下有图标（1024 / 256 / 32 / 单色 / SVG）、字标（图标当 K + `erf`，P052 Bold 转曲）与 GitHub social preview（浅色 / 深色，1280×640），说明见 `design/logo/README.md`

| 用途 | 文件 |
| --- | --- |
| README / 文档 | `design/logo/kerf-logo-256.png` |
| favicon | `design/logo/kerf-logo-32.png` |
| 字标 | `design/logo/kerf-logo-logotype.png`（1240×590） |
| GitHub social preview | `design/logo/kerf-social-preview-light.png` 或 `-dark.png`（1280×640） |
