# xray-atrust

在 VPS 上一条命令搭好伪装为 `a-trust.at`（Red Bull 免流域名）的 Xray 节点：**VLESS + WebSocket + TLS**，默认监听 `443`，自签证书。

脚本会自动完成：安装 Xray → 生成 UUID 和证书 → 写服务端配置 → 重启服务 → 放行本机防火墙 → 探测公网 IP → 输出 VLESS 分享链接和客户端 JSON。

> 仅用于学习与交流。免流是否生效、是否被计费完全取决于运营商规则，可能随时变更；请先小额测试，并自行留意套餐条款。

## 一键安装

要求：root 权限、systemd、公网 IPv4。已在 Ubuntu 22.04/24.04、Debian 12 风格的发行版上使用；RHEL / Rocky / AlmaLinux 等 systemd 发行版理论上也支持。

```bash
curl -fsSL https://raw.githubusercontent.com/bq328/xray-atrust/main/install.sh | sudo bash
```

安装完成后把终端打印的地址、UUID、路径等填进客户端；也可以直接复制 **VLESS 分享链接**导入 v2rayN / v2rayNG / Shadowrocket。

想先看代码再运行：

```bash
curl -fsSL -o install.sh https://raw.githubusercontent.com/bq328/xray-atrust/main/install.sh
less install.sh
sudo bash install.sh
```

> **重要：** 客户端里的「地址」要填你自己的 `VPS_IP`。`a-trust.at` 只填在 **SNI / Peer** 和 **Host** 里；它解析到 A-Trust 官方服务器 `84.242.9.222`，不是你的 VPS。

## 脚本做了什么

- 伪装域名为 `a-trust.at`：TLS 证书的 CN / SAN、客户端 SNI / Peer、WebSocket HTTP Host 全部对齐到这个域名。
- 传输用自签证书的 **TLS**（不是 REALITY）。实测 `a-trust.at` 最高只支持 TLS 1.2，而 REALITY 目标站需要 TLS 1.3，所以这里用兼容性最好的 WS + TLS。
- 服务端和客户端 ALPN 固定为 `http/1.1`，路径默认 `/ws`。
- 自动识别公网 IPv4；识别失败或 VPS 在 NAT 后面时可用 `--server` 指定。
- 自动处理已启用的 `ufw` / `firewalld`；**云厂商安全组仍需自己去控制台放行 TCP 443**。
- 重跑脚本会保留已有 UUID 和证书（客户端配置不失效）；只有换 `--domain` 或加 `--new-uuid` 才会变化。

## 安装选项

```bash
sudo bash install.sh [install] [选项]
```

| 参数 | 默认 | 说明 |
|---|---|---|
| `-d, --domain <域名>` | `a-trust.at` | 伪装 SNI / Host / 证书域名；只填域名，不带 `https://` |
| `--port <端口>` | `443` | Xray 监听端口（TCP） |
| `--path <路径>` | `/ws` | WebSocket 路径；只允许字母、数字、`/`、`_`、`-` |
| `--uuid <UUID>` | 沿用已有或自动生成 | 指定固定 UUID |
| `--new-uuid` | — | 强制生成新 UUID |
| `--server <地址>` | 自动探测公网 IPv4 | 写进客户端配置和分享链接的服务器地址；NAT VPS 填公网映射地址 |
| `--no-firewall` | — | 不自动改本机 ufw / firewalld（并记住该选择） |
| `--firewall` | — | 重新允许自动改本机防火墙 |
| `--upgrade` | — | 即使已安装 Xray，也运行官方脚本升级 |
| `-h, --help` | — | 显示帮助 |

示例：

```bash
# 全部默认：a-trust.at + 443 + /ws
sudo bash install.sh

# 自动探测不到 IP，或换了公网映射地址
sudo bash install.sh --server 203.0.113.10

# 换端口和路径
sudo bash install.sh --port 8443 --path /atrust

# 换 UUID（会让旧客户端失效）
sudo bash install.sh --new-uuid

# 换伪装域名并升级 Xray
sudo bash install.sh --domain example.com --server 203.0.113.10 --upgrade
```

## 日常管理

```bash
sudo bash install.sh status      # 服务状态、端口监听、配置摘要
sudo bash install.sh info        # 重新打印节点信息、分享链接、客户端 JSON 路径
sudo bash install.sh uninstall   # 停止服务并卸载本节点 + Xray
sudo bash install.sh uninstall --keep-xray   # 只删本节点文件，保留 Xray 程序
```

没有把脚本保存到本地也可以用：

```bash
curl -fsSL https://raw.githubusercontent.com/bq328/xray-atrust/main/install.sh | sudo bash -s -- info
curl -fsSL https://raw.githubusercontent.com/bq328/xray-atrust/main/install.sh | sudo bash -s -- status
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
| Host | `a-trust.at` |
| TLS / Security | `tls` |
| SNI / Peer | `a-trust.at` |
| ALPN | `http/1.1` |
| 允许不安全 / 跳过证书验证 / allowInsecure | **打开** |

### 客户端 JSON

脚本会生成完整配置：

```text
/etc/xray-atrust/client.json
```

它包含一个本地 SOCKS5 入站 `127.0.0.1:10808` 和指向 VPS 的 VLESS 出站，可直接给 Xray 内核使用。

```bash
sudo cp /etc/xray-atrust/client.json ./client.json
# 本地只需要安装 Xray 后运行：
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

这套只打 **SNI + Host**。如果 Red Bull 的规则还看目标 IP 或其他特征，可能不生效或被计费；先小额实测。

## 文件位置

| 路径 | 说明 |
|---|---|
| `/usr/local/bin/xray` | Xray 二进制（官方安装脚本安装） |
| `/usr/local/etc/xray/config.json` | 服务端配置 |
| `/usr/local/etc/xray/config.json.bak` | 覆盖前原有未托管配置的备份（若有） |
| `/usr/local/etc/xray/atrust-cert.pem` | 自签证书（CN/SAN = 伪装域名） |
| `/usr/local/etc/xray/atrust-key.pem` | 自签私钥 |
| `/etc/xray-atrust/meta.env` | 安装参数、UUID、证书指纹（root only） |
| `/etc/xray-atrust/client.json` | 客户端完整 JSON（root only） |

## 常见问题

**客户端导入成功但打不开网页？**

1. 先在 VPS 上执行 `sudo bash install.sh status`，确认 `xray 服务状态 : active`、`端口监听 : 是`。
2. 云厂商安全组 / 外层防火墙放行 TCP 443（或自定义端口）。
3. 客户端地址必须是 `VPS_IP`，不是 `a-trust.at`；SNI 和 Host 才是 `a-trust.at`。
4. 图形客户端必须打开「允许不安全 / 跳过证书验证」。
5. 看服务端日志：`journalctl -u xray -n 50 --no-pager`。

**连上了但流量没免？**

脚本只负责把 TLS SNI 和 WebSocket Host 伪装成 `a-trust.at`。运营商若按目标 IP、端口、深度包检测或套餐白名单计费，可能仍会计费。先小流量确认；必要时换 `--domain` 试白名单里的其他域名。

**重跑脚本会换 UUID 吗？**

不会。默认沿用 `/etc/xray-atrust/meta.env` 里的 UUID 和已有证书，客户端继续可用。`--new-uuid` 才会换 UUID；换 `--domain` 会重签证书并自动更新客户端 JSON。

**为什么日志提示 WebSocket 已弃用？**

较新的 Xray 会提示 WS 已弃用、推荐 XHTTP。但 WS 目前仍可用，且主流手机客户端兼容性最好，所以本项目继续用 WS + TLS；已用 Xray-core v26.11.9 做过配置校验。

**卸载会删什么？**

`uninstall` 会停止并禁用 xray，运行官方脚本卸载 Xray，并删除本节点的证书、配置和 `/etc/xray-atrust`。如果 VPS 上还有别的 Xray 节点，请先备份 `/usr/local/etc/xray/config.json`，或只用 `--keep-xray`。重装前的原始 `config.json` 会备份成 `config.json.bak`。

## License

[MIT](./LICENSE)
