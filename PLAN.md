# 只保留 25.12 ImageBuilder

仓库按这个计划改过。还没有在 GitHub Actions 上跑过这次编译。

只保留官方 OpenWrt 25.12 的 x86_64。23.05、24.10、整树编译的配置和脚本已经删除，bcm、ipq、rockchip 的目标清单也已删除。镜像仍使用 `data/etc` 里的 banner、型号名和 IPv6 前缀脚本。

编译分成四步。`1. Prepare SDK` 必须先跑，只做一次，缓存官方 SDK 和两套 Go。`2. Build Passwall`、`2. Build fchomo` 可以各自反复跑，恢复这份缓存，只编译自己的仓库，输入可以换成自己的 fork。`3. Assemble` 等要用的 2 成功后再跑，只把最近一次成功的软件包装进官方 ImageBuilder，不再编译。

## 镜像上传和网页升级

根分区是 768MB。ext4 整盘镜像大，Actions 产物和 GitHub Release 都会因为体积失败。以前工具链能传上去，是因为只传需要的文件，并且单个文件到了 1900MB 就切开。镜像沿用这个做法。

- 只上传已经 gzip 过的 `.img.gz`、校验和、`UPGRADE.txt`。不要把 ImageBuilder 的 `bin/targets` 整目录传上去，里面的未压缩 `.img` 会把上传撑爆。
- `actions/upload-artifact` 必须设 `compression-level: 0`。镜像已经是 gzip，再压一次会占满磁盘，上传中途失败。
- Assemble 这个工作流要有 `contents: write`，用 `gh release create` 发到 Release。标签是 `x86_64-<版本>-<run_number>`。产物和 Release 用同一批文件。
- 单个文件达到 1900MB 时，按以前工具链的办法 `split -d -b 1900M`，拆成 `.00`、`.01`，原文件删掉。下载后 `cat` 拼回去再使用。
- 网页升级用 **squashfs-combined-efi.img.gz**。在已经装好的 OpenWrt 里：系统 -> 备份与升级 -> 刷写新的固件镜像，上传这一个。它比整盘镜像小。
- **ext4-combined-efi.img.gz** 用来写入新硬盘。不要拿它在网页里升级。缺了 squashfs 这一个，组装就停止。

## 拖入安装软件包

系统 -> 本地安装软件包。把 `.apk` 或 `.ipk` 拖进页面就会安装。25.12 的包是 apk，用 `apk add --allow-untrusted`。系统里没有 opkg 时，`.ipk` 会直接说明装不了，请改用 `.apk`。这个页面随镜像文件放进去，不单独编译。

这个仓库没有更早的 Cursor 对话。下面的历史来自 git 提交，以及已经删除的整树工作流里写过的检查。

## 版本

官方没有 26.x 稳定发布。要用的版本是 **25.12.6**（2026-10-18，版本号 `r33311-981c978eff`）。x86/64 的 ImageBuilder 和 SDK 都在。

25.12.6 锁定的 packages feed 是 `093d551675b1119a06ef224d419905e8d6b2af1a`。这份 feed 的默认 Go 是 **1.26.9**。同一份 feed 里还有可选的 **Go 1.27.5**（`golang1.27/host`）。编译器是 GCC 14.3.0。软件包格式是 apk，不是 ipk。

## Passwall 和 25.12.6

LuCI 包版本 26.12.1 是插件版本，不是 OpenWrt 26。feed 继续跟踪 `main`。运行时依赖在 25.12.6 里都有：`luci-compat`、`luci-lua-runtime`、`dnsmasq-full`、`firewall4`、`lyaml`。透明代理用 nftables。25.12 默认就是 firewall4，不要打开 iptables 透明代理，否则会把 `iptables-zz-legacy` 和已经在用的 `iptables-nft` 装到一起。

当前 main 上三个核心的 Go 版本：

| 包 | 上游版本 | go.mod | 25.12.6 默认 Go 1.26.9 |
|---|---|---|---|
| sing-box | 1.14.9 | go 1.26.0 | 能编 |
| xray-core | 26.11.9 | go 1.27 | 不能用默认 `golang/host` |
| mihomo（fchomo） | 1.19.35 | go 1.20 | 能编 |

xray 的依赖报错就是这一条：`go.mod requires go >= 1.27`。OpenWrt 编 Go 包时设置了 `GOENV=off`，不会自己下载一个更新的 Go。处理方式是改 xray 的 `PKG_BUILD_DEPENDS`，从 `golang/host` 改成这份 feed 里已有的 `golang1.27/host`。这只多编一个宿主 Go，不重编 OpenWrt。`imagebuilder/build-passwall.sh` 在安装 feed 之后做这个替换，替换失败就停止。

不要选、并且 `defconfig` 之后如果被重新打开就失败的选项：

- SmartDNS：x86_64 上默认开。以前开过会把网络拖垮。
- Geoview、V2ray Plugin、Simple Obfs：x86_64 上默认开，编不过就让整次包编译失败。
- Shadowsocks Rust Client：x86_64 上默认开，会把 Rust 编进这次任务。
- Iptables 透明代理：和 nft 冲突。

`chinadns-ng` 现在是 `luci-app-passwall` 的硬依赖，必须留下。README 里不选的是单独的 ChinaDNS-NG 应用，不是这个库。

官方 packages feed 里也有 `sing-box`、`xray-core`、`chinadns-ng`。镜像里必须装 SDK 编出来的那一份。本地 apk 索引生成失败以前被 `|| true` 吞掉，ImageBuilder 就会去官方源找，然后报依赖冲突。现在索引失败会停止。

sing-box 还依赖 `kmod-inet-diag` 和 `kmod-netlink-diag`。这两个走官方 kmod 源，已经写进 `packages-2512.txt`。

## fchomo 和 25.12.6

上游要求 OpenWrt >= 24.10，并且使用 firewall4。25.12.6 满足这两条。安装脚本用 `BUILD_ID` 判断版本，门槛是 24.10 的 `r28158`。25.12.6 是 `r33311`，检查能过。

`mihomo` 1.19.35 声明 `go 1.20`，用默认 Go 1.26.9 编。`yq` 4.53.6 在这份 packages feed 里，由官方源安装，不在 SDK 里重编。`kmod-nft-tproxy`、`dnsmasq-full`、`firewall4` 也是官方包。

还要守住的编译条件，缺了会让 fchomo 这一步失败，但仍然不用重编 OpenWrt：

- 按上游方式克隆，并初始化 `js-md5` submodule。不初始化的话 `md5.js` 是断掉的符号链接。
- 打包 `mihomo` 时上游脚本调用 `upx`。工作流安装 `upx-ucl`。
- `luci-app-fchomo` 的 `.prepare.sh` 编译时从 GitHub 下载 jq、gm、minify。API 限流会让这个包失败。失败后只重跑 fchomo 这个 Action。

结论：fchomo 和 25.12.6 兼容。它和 Passwall 共用准备好的 SDK，各自一个 Action，只编译自己的包。

## 以前导致重新编译的错误

不要再做这些事：

1. **工具链版本套错。** 提交 `重新编译工具链`（`c6d9c330`）。24.10 的 GCC 13 工具链被拿去编 25.12，25.12 要 GCC 14。现在只用同一版本的官方 SDK，不再保存、复用自己编的工具链。
2. **把 `staging_dir/host/bin` 加进 PATH。** 那些包装脚本盖住系统的 git、bash、grep，OpenWrt 的前提检查直接失败，然后整次重跑。SDK 脚本不要改 PATH。
3. **Passwall 和内核、全部软件包一次编。** Passwall 在配置里是 `=y`。`IGNORE_ERRORS="m n"` 只忽略模块包和未选中的包，盖不住它。它一失败，下次就重编内核和所有包。现在只编选中的包。
4. **25.12 整树配置把 passwall feed 关掉。** 旧的 `configs/for_openwrt2512/x86_64.config` 里有 `# CONFIG_FEED_passwall_packages is not set`，`make defconfig` 会把包拿掉。这份配置已经删除，不要再接回 Action。
5. **24.10 上 sing-box 和官方包撞车。** 提交 `修复singbox报错24`（`7258b048`）改的是 `fix.sh` 和 24.10 配置：删掉官方 feed 里的 sing-box、xray、chinadns-ng，改用 Passwall 的。ImageBuilder 这条线用本地 apk 盖过官方同名包，索引必须生成成功。
6. **iptables 和 nft 混装。** 提交 `fix-iptables-nft`（`8a60da22`）。软件包清单去掉 `iptables-zz-legacy`，Passwall 只用 nftables 透明代理。
7. **24.10 上为了过编译去掉 Docker。** 提交 `remover-docker-24.10`（`f9a9cac6`）。当前软件包清单里不要加回 docker。
8. **磁盘被整树编译写满。** 旧工作流才去做 btrfs 合并磁盘。不要为了 Passwall 或 fchomo 退回整树编译。

## 这次脚本里已经按上面收紧的地方

- xray-core 改为 `golang1.27/host`，并安装 `golang1.27`。
- `defconfig` 之后检查 SmartDNS、Geoview、V2ray Plugin、Simple Obfs、Shadowsocks Rust、Iptables 透明代理没有被重新打开。
- 本地 apk 索引生成失败就停止。
- 软件包清单补上 `kmod-netlink-diag`。
- 固件只上传 gzip 镜像，Actions 不再二次压缩，超过 1900MB 就拆开，并发布 Release。网页升级用 squashfs 那一个。
- 镜像里带「本地安装软件包」，拖入 `.apk` 或 `.ipk` 即可安装。
