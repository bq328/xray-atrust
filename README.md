# xray-atrust

在 VPS 上一键搭好伪装成免流域名的 Xray 节点：**VLESS + WebSocket + TLS**，自签证书。默认伪装域名 `a-trust.at`（Red Bull 免流）、端口 `443`、WS 路径 `/ws`。

脚本会自动完成：安装 Xray → 生成 UUID 和证书 → 写服务端配置 → 重启服务 → 放行本机防火墙 → 探测公网 IP → 输出 VLESS 分享链接和客户端 JSON；另外带**交互菜单、可视化选项、健康检查和卸载菜单**。

> 仅用于学习与交流。免流是否生效、是否被计费完全取决于运营商规则，可能随时变更；请先小额测试，并自行留意套餐条款。

## 一键安装

要求：root 权限、systemd、公网 IPv4。适用于 Ubuntu 22.04/24.04、Debian 12 等，RHEL / Rocky / AlmaLinux 等 systemd 发行版理论上也支持。

```bash
curl -fsSL https://raw.githubusercontent.com/bq328/xray-atrust/main/install.sh | sudo bash
```

在终端里运行会进入**交互管理菜单**：

```text
==============================================
  xray-atrust 1.2.0 — 管理菜单
==============================================
  1) 安装 / 重装节点（免流域名、端口可选可自定义）
  2) 查看节点信息 / 导入链接
  3) 测试节点健康状况
  4) 查看服务状态
  5) 卸载节点
  0) 退出
```

选 `1` 进入安装设置，按提示选择免流域名和端口即可。全自动、不询问的默认安装：

```bash
curl -fsSL https://raw.githubusercontent.com/bq328/xray-atrust/main/install.sh | sudo bash -s -- install --yes
```

想先看代码再运行：

```bash
curl -fsSL -o install.sh https://raw.githubusercontent.com/bq328/xray-atrust/main/install.sh
less install.sh
sudo bash install.sh          # 交互菜单
sudo bash install.sh info     # 命令行子命令也照常可用
```

> **重要：** 客户端里的「地址」要填你自己的 `VPS_IP`。伪装域名只填在 **SNI / Peer** 和 **Host** 里。比如 `a-trust.at` 解析到 A-Trust 官方服务器 `84.242.9.222`，不是你的 VPS。
>
> 如果你填的是自定义 IP 作为伪装目标，客户端的「地址」仍然是 `VPS_IP`；伪装 IP 只放在 SNI / Host 与证书里。

## 新功能一览

### 1. 免流域名预设 / 自定义

交互安装时会显示：

```text
请选择免流域名（SNI / Host）：
  1) a-trust.at（默认，Red Bull 免流）
  2) kws2.web.telegram.org（Telegram Web K，DC2）
  3) zws2.web.telegram.org（Telegram Web A，DC2）
  4) 自定义域名 / IP
  当前值：a-trust.at
请输入序号 [1-4，回车使用 a-trust.at]:
```

- 选 `1`：使用 `a-trust.at`
- 选 `2`：使用 `kws2.web.telegram.org`（Telegram Web K 旧版 DC2 的当前 WebSocket 入口）
- 选 `3`：使用 `zws2.web.telegram.org`（Telegram Web A 当前 DC2 的 WebSocket 入口）
- 选 `4`：手动输入自定义域名或 IP，例如 `example.com`、`203.0.113.20`、`2001:db8::1`（IPv4 / IPv6 都支持）
- 也支持直接输入域名 / IP，脚本会自动识别
- 非法输入会提示并重新询问；已有安装直接回车可保留当前值

自定义为 IP 时，证书的 SAN 自动写成 `IP:...`，HTTP Host 对 IPv6 自动加方括号，分享链接参数也会做 URL 编码。

> **关于旧预设 `venus.web.telegram.org`**：Telegram Web K 从 2026-12-25 的构建开始改用 `kws{DC}.web.telegram.org`（`kws1`~`kws5`），Web A 从 2026-12-28 的构建开始改用 `zws{DC}.web.telegram.org`（`zws1`~`zws5`），旧版 `venus/pluto/aurora/vesta/flora.web.telegram.org` 仍保留在兼容 / 回退逻辑中，但已不是新版默认 WebSocket 入口。老域名仍能解析并返回 WebSocket 101，但 Travelgoogoo 等按活跃域名维护白名单的免流可能已把它们移除，表现为节点能连但流量照扣。请优先改用选项 2 / 3；若仍计费，再用选项 4 或 `--domain` 试其他活跃 DC 入口（例如 `kws4.web.telegram.org`、`zws4.web.telegram.org`），并见下文「Telegram 免流域名失效排查」。

### 2. 端口可自定义，默认 443

安装时提示：

```text
端口设置（默认 443，可自定义）：
请输入监听端口 [1-65535，回车使用 443]:
```

直接回车用 `443`，或输入 `1-65535` 的任意端口（例如 `8443`）。重装时直接回车会保留当前端口。改端口后记得在云厂商安全组放行新的 TCP 端口。

### 3. 卸载节点菜单

主菜单选 `5` 会进入卸载子菜单：

```text
================ 卸载节点 ================
  1) 仅卸载本节点，保留 Xray 程序
  2) 完全卸载：本节点 + Xray（默认）
  0) 返回
```

选择后会再确认一次 `[y/N]`，避免误操作。

### 4. 健康检查

主菜单选 `3`，或命令行：

```bash
sudo bash install.sh health
# 别名：check / test
```

健康检查共 7 项：

1. systemd 的 xray 服务是否 `active`
2. TCP 端口是否在本机监听
3. 服务端配置语法校验
4. 服务端配置中的 UUID 是否与安装记录一致
5. 证书存在且覆盖当前伪装域名 / IP
6. 证书 SHA-256 是否与安装记录一致
7. **真实代理链路测试**：在本机临时起一个 Xray 客户端，通过回环地址连接本机服务端，完整走 VLESS + WebSocket + TLS，再经 SOCKS5 访问外网；验证 TLS / WS 握手、UUID、证书固定和 VPS 出口

最后一项会依次尝试多个测试地址（gstatic、Cloudflare、1.1.1.1、ipify、百度），任意一个返回 HTTP 200/204 即通过。失败时会额外做直连对照，帮助判断是代理链路还是 VPS 出口 / DNS 的问题。

健康检查退出码：`0` 正常，`1` 有异常。注意第 7 项走本机回环，**不检查云安全组**，外部入口仍需自行确认放行。

## Telegram 免流域名失效排查（Travelgoogoo 等）

`venus.web.telegram.org` 不是 Travelgoogoo 自有的域名，而是 Telegram Web 的旧 WebSocket 入口之一（旧版 Web K/A 的 DC2，证书为 `*.web.telegram.org`，IP `149.154.167.99`，TLS 1.2，ALPN `http/1.1`）。它能解析、能完成 TLS/WSS 握手，不代表还在免流白名单里。

### 为什么可能失效

1. **最可能原因：Telegram 切换了 WebSocket 入口**。2026-12-25 的 Web K 构建在 DC2 使用 `kws2.web.telegram.org`；2026-12-28 的 Web A 构建改用 `zws2.web.telegram.org`。源码中旧 `pluto/venus/aurora/vesta/flora` 仍保留在兼容 / 回退逻辑中，但新版默认 WebSocket 连接不再选它们。若 Travelgoogoo 的 DPI 白名单按「当前活跃的 Telegram Web 域名」更新，老 `venus` 就会被移除：现象是节点本身能连（本机健康检查全绿），但在 Travelgoogoo eSIM 上走流量会被计费。
2. **运营商侧从 SNI 白名单收紧为 IP / 路径 / 指纹等更严格匹配**：如果换成新域名后仍计费，说明它不再接受任意 VPS IP 的「只伪装 SNI/Host」，而是校验 Telegram 的 IP 段、`/apiws` 路径、`Sec-WebSocket-Protocol: binary` 子协议或 TLS 指纹。旧 `venus` 入口只支持 TLS 1.2，不能直接切到 REALITY。
3. **其他排查项**：eSIM 套餐/365 天会员是否有效、是否触发 Fair Usage（异常高流量/长期漫游）、当前漫游网络是否换了上游、以及 VPS IP 端口是否被运营商单独限速或阻断。

### 解决方法（按优先级试）

先用当前活跃的 Telegram WebSocket 入口做 SNI/Host，仍用本项目的自签 VLESS + WS + TLS（它支持 TLS 1.2，`kws*`/`zws*` 也一样），**不需要 REALITY**：

```bash
# 首选：Telegram Web K DC2（当前主入口之一）
sudo bash install.sh install --domain kws2.web.telegram.org --path /ws --yes

# 备选：Telegram Web A DC2
sudo bash install.sh install --domain zws2.web.telegram.org --path /ws --yes

# 若你的 Telegram 账号/运营商落在其他 DC，可试对应活跃入口：
# kws1/3/5、zws1/3/5、kws4、zws4
```

只需换 SNI/Host，**客户端地址仍是 VPS_IP**；换 `--domain` 会自动重签证书并更新客户端 JSON。之后重新复制 VLESS 链接或手动把图形客户端的 SNI/Host 改成新域名，iOS/Android 上先关 Wi-Fi 小额测流量是否仍计费。

若新域名还是照扣：

```bash
# 更像真实 Telegram Web：把路径也对齐为 /apiws
sudo bash install.sh install --domain kws2.web.telegram.org --path /apiws --yes
```

并在测试期关闭 QUIC/UDP（只走 TCP 443）、只测几十 MB。若多个新域名 + `/apiws` 都不免流，基本可判定 Travelgoogoo 已改为 IP/DPI 级别校验，仅靠换域名无法解决；需要在免流侧用能落到 Telegram 白名单 IP/特征的中转，或直接问 Travelgoogoo 客服当前 unlimited messaging 支持的域名/IP 清单。

> 说明：新版 `kws2` / `zws2` 与旧版 `venus` 一样都是 TLS 1.2、ALPN `http/1.1`、证书 `*.web.telegram.org`，所以脚本生成的 WS + TLS 配置无需改变协议。老 `venus` 仍能解析并返回 WebSocket 101，因此「域名 ping 得通」不能证明它还有免流效力。

## 脚本做了什么

- 自动安装 Xray 官方脚本
- 生成 UUID、CN / SAN 为伪装域名或 IP 的自签证书
- 写 VLESS + WebSocket + TLS 服务端配置，SNI / Host 全部对齐伪装目标
- 传输用自签证书 **TLS**（不是 REALITY）。实测 `a-trust.at` 最高只支持 TLS 1.2，而 REALITY 目标站需要 TLS 1.3，所以用兼容性最好的 WS + TLS
- 服务端和客户端 ALPN 固定为 `http/1.1`，路径默认 `/ws`
- 自动识别公网 IPv4；识别失败或 VPS 在 NAT 后面时可用 `--server` 指定
- 自动处理已启用的 `ufw` / `firewalld`；**云厂商安全组仍需自己去控制台放行 TCP 端口**
- 重跑脚本默认保留已有 UUID 和证书（同一伪装目标下客户端配置不失效）；只有加 `--new-uuid` 或更换伪装域名 / IP 才需要更新客户端配置

## 命令行用法

```bash
sudo bash install.sh                          # 终端下打开管理菜单；无 TTY 时按默认安装
sudo bash install.sh [install] [选项]          # 安装 / 重装；终端下会询问域名和端口
sudo bash install.sh menu                     # 强制打开管理菜单
sudo bash install.sh status                   # 查看运行状态
sudo bash install.sh info                     # 查看节点信息、分享链接和客户端 JSON 路径
sudo bash install.sh health                   # 测试节点健康状况（别名 check / test）
sudo bash install.sh uninstall                # 卸载节点：终端下会确认；无 TTY 直接执行
sudo bash install.sh uninstall --keep-xray    # 仅卸载本节点，保留 Xray 程序
sudo bash install.sh help                     # 显示帮助
```

### install 选项

| 参数 | 默认 | 说明 |
|---|---|---|
| `-d, --domain <域名/IP>` | `a-trust.at` | 伪装 SNI / Host / 证书域名；接受 `a-trust.at`、`kws2.web.telegram.org`、`zws2.web.telegram.org`、任意域名或 IPv4 / IPv6 |
| `--port <端口>` | `443` | Xray 监听端口（TCP），范围 1-65535 |
| `--path <路径>` | `/ws` | WebSocket 路径；只允许字母、数字、`/`、`_`、`-` |
| `--uuid <UUID>` | 沿用已有或自动生成 | 指定固定 UUID |
| `--new-uuid` | — | 强制生成新 UUID |
| `--server <地址>` | 自动探测公网 IPv4 | 写进客户端配置和分享链接的服务器地址；NAT VPS 填公网映射地址 |
| `--no-firewall` | — | 不自动改本机 ufw / firewalld（并记住该选择） |
| `--firewall` | — | 重新允许自动改本机防火墙 |
| `--upgrade` | — | 即使已安装 Xray，也运行官方脚本升级 |
| `-y, --yes, --non-interactive` | — | 不询问，直接使用命令行参数 / 已保存值 / 默认值 |
| `-h, --help` | — | 显示帮助 |

> 命令行模式下 `--domain` 要填真实的域名或 IP，不是序号；序号 `1/2/3/4` 只用于交互菜单。只要传了 `--domain` 就不会再询问域名，传了 `--port` 就不会再询问端口。

### 示例

```bash
# 全自动默认安装：a-trust.at + 443 + /ws
sudo bash install.sh install --yes

# 选项 2 域名 + 自定义端口 8443（全自动）
sudo bash install.sh install --domain kws2.web.telegram.org --port 8443 --server 203.0.113.10 --yes

# 选项 3 域名（Telegram Web A 当前入口）
sudo bash install.sh install --domain zws2.web.telegram.org --server 203.0.113.10 --yes

# 自定义域名，端口默认 443
sudo bash install.sh install --domain example.com --server 203.0.113.10 --yes

# 自定义 IP 作为伪装目标
sudo bash install.sh install --domain 203.0.113.20 --port 443 --server 198.51.100.10 --yes

# 只改 UUID（会让旧客户端失效）
sudo bash install.sh install --new-uuid --yes

# 换伪装目标并升级 Xray
sudo bash install.sh install --domain example.com --server 203.0.113.10 --upgrade --yes

# 非交互卸载
sudo bash install.sh uninstall --yes
sudo bash install.sh uninstall --keep-xray --yes
```

没有把脚本保存到本地也可以用：

```bash
BASE=https://raw.githubusercontent.com/bq328/xray-atrust/main/install.sh
curl -fsSL "$BASE" | sudo bash -s -- info
curl -fsSL "$BASE" | sudo bash -s -- status
curl -fsSL "$BASE" | sudo bash -s -- health
```

## 客户端设置

### 图形客户端字段

| 项目 | 值 |
|---|---|
| 协议 | VLESS |
| 地址 / Address | `VPS_IP` |
| 端口 | 安装时设置，默认 `443` |
| UUID | 脚本输出，或 `sudo bash install.sh info` 查看 |
| 流控 / Flow | 留空（这套是 WS，不是 Vision） |
| 传输 | `ws` |
| 路径 | 默认 `/ws` |
| Host | `a-trust.at`（或你选择的 `kws2.web.telegram.org` / `zws2.web.telegram.org` / 自定义域名或 IP） |
| TLS / Security | `tls` |
| SNI / Peer | 同 Host |
| ALPN | `http/1.1` |
| 允许不安全 / 跳过证书验证 / allowInsecure | **打开** |

### 客户端 JSON

脚本会生成完整配置：

```text
/etc/xray-atrust/client.json
```

它包含一个本地 SOCKS5 入站 `127.0.0.1:10808` 和指向 VPS 的 VLESS 出站，可直接给 Xray 内核使用：

```bash
sudo cp /etc/xray-atrust/client.json ./client.json
# 本地安装 Xray 后运行：
xray run -c ./client.json
```

这份 JSON 用自签证书的 SHA-256 指纹做证书固定：

```json
"tlsSettings": {
  "serverName": "a-trust.at",
  "pinnedPeerCertSha256": "<证书 SHA-256>",
  "alpn": ["http/1.1"]
}
```

这样不用开 `allowInsecure`。**注意：** Xray-core v26.11.9 已移除 `allowInsecure`，仍写着它的旧版客户端配置会直接报错；脚本生成的 JSON 已适配。很旧的客户端内核如果不认识 `pinnedPeerCertSha256`，就改用图形客户端并打开「允许不安全」。

## 手机端测试

1. 关 Wi-Fi，只保留蜂窝数据。
2. 导入节点。Android 用 v2rayNG 并开 VPN / TUN 模式接管全部流量；iOS 用 Shadowrocket，全局路由设为「代理」，不要走规则直连。
3. DNS 也走代理；能关 IPv6 就关，或让 VPN 完整接管 IPv6，避免漏出去的流量按普通流量计费。
4. 先停掉后台大更新，只测试几十 MB，然后到运营商 App 查流量详单。

这套只打 **SNI + Host**（自定义 IP 时按 Host / 目标特征）。如果运营商规则还看目标 IP 或其他特征，可能不生效或被计费；先小额实测。

## 文件位置

| 路径 | 说明 |
|---|---|
| `/usr/local/bin/xray` | Xray 二进制（官方安装脚本安装） |
| `/usr/local/etc/xray/config.json` | 服务端配置 |
| `/usr/local/etc/xray/config.json.bak` | 上一次配置的备份（覆盖 / 重装前生成，若有） |
| `/usr/local/etc/xray/atrust-cert.pem` | 自签证书（CN/SAN = 伪装域名或 IP） |
| `/usr/local/etc/xray/atrust-key.pem` | 自签私钥 |
| `/etc/xray-atrust/meta.env` | 安装参数、UUID、证书指纹（root only） |
| `/etc/xray-atrust/client.json` | 客户端完整 JSON（root only） |

## 常见问题

**为什么不带参数运行和以前不一样了？**

在终端里现在默认打开管理菜单，方便选域名、端口、健康和卸载。自动化场景请加 `--yes` 或显式写 `install`；在没有 TTY 的环境（CI、管道重定向）下，不带参数仍会按默认值直接安装。

**客户端导入成功但打不开网页？**

1. 在 VPS 上执行 `sudo bash install.sh health`，先看 7 项里哪项失败；或 `sudo bash install.sh status`。
2. 云厂商安全组 / 外层防火墙放行 TCP 443（或你自定义的端口）。
3. 客户端地址必须是 `VPS_IP`，不是伪装域名；SNI 和 Host 才是 `a-trust.at` / `kws2.web.telegram.org` / `zws2.web.telegram.org` / 自定义值。
4. 图形客户端必须打开「允许不安全 / 跳过证书验证」。
5. 看服务端日志：`journalctl -u xray -n 50 --no-pager`。

**健康检查第 7 项失败怎么办？**

脚本会判断 VPS 直连外网是否正常：直连正常说明是代理链路问题，看临时客户端日志和 `journalctl -u xray -n 50 --no-pager`；直连也失败则可能是 VPS 出口 / DNS，未必是节点本身故障。注意健康检查走本机回环，不探测云安全组。

**连上了但流量没免？**

脚本只负责把 TLS SNI 和 WebSocket Host 伪装成你选的免流域名 / IP。运营商若按目标 IP、端口、深度包检测或套餐白名单计费，可能仍会计费。先小流量确认；必要时换 `--domain` 试白名单里的其他域名。

**重跑脚本会换 UUID 吗？**

不会。默认沿用 `/etc/xray-atrust/meta.env` 里的 UUID 和已有证书的同一伪装目标。`--new-uuid` 才换 UUID；换 `--domain` 会重签证书并自动更新客户端 JSON。图形客户端开着「允许不安全」不受证书更换影响，但用固定 SHA-256 的 `client.json` 需要重新复制（脚本已自动更新）。

**为什么日志提示 WebSocket 已弃用？**

较新的 Xray 会提示 WS 已弃用、推荐 XHTTP。但 WS 目前仍可用，且主流手机客户端兼容性最好，所以本项目继续用 WS + TLS；已用 Xray-core v26.11.9 做过配置校验。

**卸载会删什么？**

`uninstall` 会停止并禁用 xray，运行官方脚本卸载 Xray，并删除本节点的证书、配置和 `/etc/xray-atrust`。如果 VPS 上还有别的 Xray 节点，请先备份 `/usr/local/etc/xray/config.json`，或只选「保留 Xray 程序 / `--keep-xray`」。重装前的配置会备份成 `config.json.bak`。

## 已验证

- `bash -n`、ShellCheck 0.12.0 零警告
- 使用 Xray-core v26.11.9 校验：`a-trust.at`、`kws2.web.telegram.org`、`zws2.web.telegram.org`、自定义 IPv4、自定义 IPv6 五种目标的生成配置均 `Configuration OK`
- 在回环环境实测健康检查通过：临时客户端经 VLESS + WS + TLS 与证书固定连接到本机 Xray，再访问外网成功

## License

[MIT](./LICENSE)
