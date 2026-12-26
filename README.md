# 南师大 VPN 与 Clash Verge Rev 双开修复 · Windows

单开 Clash 能用 ChatGPT 和 Codex，一登录南京师范大学的 EasyConnect 就断网？这个工具处理在 Windows 上实测遇到的两处冲突，让 OpenAI 连接走 Clash，学校网站继续走校园 VPN。

**[下载 ZIP](https://github.com/3978742283-eng/nnu-clash-verge-fix/archive/refs/heads/main.zip)**　·　[查看修复原理](#为什么只改路由还不够)　·　[出现问题如何还原](#如何还原)

> **使用前请留意**　工具会写入一条持续生效的 Windows 域名解析策略，影响这台电脑上使用系统 DNS 的所有用户。适合常开 Clash 虚拟网卡的个人电脑。关闭 TUN、换订阅或卸载 Clash 前，请先还原。否则 ChatGPT 和 OpenAI 域名可能无法解析。

## 三步使用

1. **先断开 EasyConnect。** 打开 Clash Verge Rev，选中常用订阅，开启「虚拟网卡模式」和自动路由。先确认单开 Clash 时能使用 ChatGPT 或 Codex。
2. **完整解压 ZIP**，双击 `1-安装修复.cmd`。看到 Windows 管理员提示后，核对是本工具调用的 Windows PowerShell，确认后等待「安装及基础连接验证通过」。过程中 TUN 会短暂重连。
3. **登录 EasyConnect**，等待校园网络连接好，双击 `2-双开检测.cmd`。正常时会显示「双开检测通过」。再试着用 Codex 发一条消息，并打开你常用的校内资源。

日常使用只需打开 Clash 虚拟网卡，再登录校园 VPN。无需反复安装，不需要 Python、Node.js、额外代理程序或常驻脚本。

| 双击入口 | 做什么 |
| --- | --- |
| `1-安装修复.cmd` | 识别并备份当前订阅的默认扩展脚本，更新 TUN 路由，申请管理员权限设置 OpenAI 专用 DNS |
| `2-双开检测.cmd` | 只读查看配置及选路，匿名测试 Codex、OpenAI API 和南师大官网 |
| `3-一键还原.cmd` | 核对并移除本工具添加的 DNS 规则，恢复原订阅脚本及运行路由 |

**Windows 提示脚本被阻止时**，请先确认下载来源并检查代码。若系统给下载的 ZIP 添加了网络标记，可在 ZIP 的「属性」中查看「解除锁定」，然后重新解压。不要关闭防病毒软件，也不需要永久修改 PowerShell 的执行策略。受组织策略管理的电脑请联系管理员。[微软的执行策略说明](https://learn.microsoft.com/zh-cn/powershell/module/microsoft.powershell.core/about/about_execution_policies?view=powershell-5.1)

## 适用条件

- 原始双开实测环境为 64 位 Windows 11、Clash Verge Rev 2.6.0、Mihomo 1.19.35、深信服 EasyConnect 7.6.7。自动安装器依赖 Windows PowerShell 5.1 和系统自带的 `curl.exe`。
- 使用安装版 Clash Verge Rev 的默认数据目录、标准版 `verge-mihomo` 内核和 Meta Tunnel 网卡。当前配置启用 DNS，模式为 `fake-ip`，地址池为 `198.18.0.1/16`。程序会确认本机 DNS 对两个测试域名返回该地址池中的地址。
- 只支持一份独立的默认或空白订阅扩展脚本。已有自定义脚本、共享扩展、路由排除项或冲突的域名解析策略时，安装器会停止。请勿为了运行工具删除自己的配置。
- 只处理这组 IPv4 虚拟路由和 OpenAI 域名。其他学校、其他 VPN、浏览器自带的安全 DNS、不同地址池、节点不可用和账号权限问题需要单独排查。

## 怎样判断修好了

| 检测项 | 预期结果 |
| --- | --- |
| `198.18.0.2`、`chatgpt.com`、`api.openai.com` | 走 Meta |
| `www.nnu.edu.cn`、`lib.nnu.edu.cn` | 双开时走 EasyConnect |
| Codex、OpenAI API | 通常返回 `401`。请求没有携带登录凭据，这说明已收到服务器响应 |
| 南师大官网 | 返回 `200` 或正常重定向 |

只看到「基础连接通过」表示本轮没有全程检测到校园 VPN。重新登录 EasyConnect 后再测。若本机代理有响应而系统路径失败，请检查虚拟网卡、当前订阅和 DNS 策略。遇到证书错误时请保留证书校验。

原始故障机上，只修路由时系统连接连续三轮失败，本机代理仍能收到响应。加入专用解析策略后，双开状态下三轮 Codex 和 OpenAI API 共六次请求均返回 `401`，南师大官网返回 `200`。图书馆域名走校园网卡，匿名访问首页返回 `412`。以上结果不证明馆藏数据库登录、下载权限或所有电脑都可用。

## 为什么只改路由还不够

1. **虚拟地址被校园 VPN 接走。** 这台电脑上的 EasyConnect 给 `198.18.0.0/16` 添加了 16 条更具体的路由。Clash 的 DNS 地址和虚拟地址因此指向了校园网卡。[订阅扩展脚本](src/NNU.js) 保留 Clash 原来的 IPv4 默认路由，为 `198.18.0.2` 添加一条主机路由，再用 28 条前缀覆盖 `198.18.0.4` 至 `198.18.255.255`。没有删除学校下发的路由。
2. **系统优先询问校园 DNS。** EasyConnect 登录后，实测连 Meta 网卡的 DNS 列表也以校园服务器开头。Windows 若直接拿到真实 IP，前一步的虚拟路由便不会命中。[DNS 脚本](src/Dns.ps1) 用 Windows NRPT 仅将 `chatgpt.com`、`openai.com` 及其子域名交给 `198.18.0.2`。学校域名仍按系统原有方式解析。

程序通过 Clash 的本机命名管道读取和更新 TUN，校验 Windows 的实际路由。它不修改订阅原文、学校 VPN 客户端、证书信任或系统代理。新增与删除 DNS 规则时会刷新系统 DNS 缓存。

相关资料见 [Clash Verge Rev 扩展机制](https://www.clashverge.dev/guide/extend.html)、[Mihomo TUN 配置](https://wiki.metacubex.one/config/inbound/tun/)、[Mihomo DNS 配置](https://wiki.metacubex.one/config/dns/) 和 [Windows 名称解析策略表](https://learn.microsoft.com/en-us/windows-server/networking/dns/name-resolution-policy-table)。

## 如何还原

**先断开 EasyConnect，再双击 `3-一键还原.cmd`**，确认 Windows 提示即可。不要先删除工具或备份。若运行接口不可用，完全退出 Clash Verge，再执行还原。

- 安装记录和默认扩展的原始字节保存在 `%LOCALAPPDATA%\NNU-Clash-Verge-Fix\state.json`。正常还原后自动清理。工具只写当前订阅的专用扩展，不修改全局 `Script.js`。
- 系统规则名为 `NNU-Clash-Verge-OpenAI-v1`。还原会核对标识、安装编号、域名和解析地址。若安装记录缺失，工具会在确认规则完整后提示输入 `DNS`，仅撤回这一条全机规则。之后请回到原 Windows 账号核对订阅扩展。
- 如果你安装后编辑过脚本，工具会保留编辑及备份。先保存自己的改动，核对 `state.json` 中的 `Script` 标识，在 Clash Verge 中处理对应的订阅扩展，避免直接覆盖其他内容。
- 若直接关闭安装窗口或断电，请先执行还原。重启 Clash、切换配置或客户端升级后，建议再做一次双开检测。

## 隐私与测试

脚本在本机读取配置索引、必要的 DNS 设置和运行状态。网络测试使用匿名 HTTPS 请求，不需要学校密码、Cookie 或 OpenAI API Key。工具不上传订阅或日志。反馈问题时只提供版本号、检测项和错误码，请勿上传订阅链接、完整 YAML、账号或未脱敏的日志。

开发者可在仓库根目录运行以下离线测试。普通使用无需运行它们。

```powershell
powershell.exe -NoProfile -File .\tests\offline.ps1
node .\tests\routes.test.js
```

PowerShell 测试使用临时订阅与模拟网络操作，覆盖安装、重复执行、授权取消、出错回滚和还原。JavaScript 测试逐个核对 65,536 个虚拟地址。公开版的安装及还原流程经过模拟测试，原始路由和解析方案经过上述实机双开测试。

本项目由社区维护，与南京师范大学、深信服、Clash Verge Rev 和 OpenAI 无官方关联。请在获准使用的网络环境内操作。

[MIT 许可证](LICENSE)
