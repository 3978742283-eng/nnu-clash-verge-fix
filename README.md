# 南师大 VPN 与 Clash Verge Rev 双开修复 · Windows

单开 Clash 能上网，登录南京师范大学 EasyConnect 后 Codex 断线，或 Chrome 打不开 Google？本工具针对 Windows 上实测的虚拟路由和 DNS 冲突，让所选域名交给 Clash 处理，保留校园 VPN 的路由与学校域名解析。

**[下载 ZIP](https://github.com/3978742283-eng/nnu-clash-verge-fix/archive/refs/heads/main.zip)**　·　[旧版升级](#旧版升级或切换安装模式)　·　[网页分流](#可选网页分流)　·　[还原](#如何还原)

> **使用前请留意**　适用于常开 Clash 虚拟网卡的个人电脑。工具会添加持续生效的 Windows 域名解析策略，影响这台电脑上使用系统 DNS 的所有用户和应用。长期关闭 TUN、换用不兼容配置或卸载 Clash 前请先还原，否则纳入规则的域名可能无法解析。

## 三步使用

1. **断开 EasyConnect。** 启动 Clash Verge Rev，选好订阅，打开虚拟网卡与自动路由。确认只开 Clash 时 ChatGPT 和 Codex 能用。
2. **完整解压 ZIP，下面两个安装入口二选一。** 按 Windows 提示确认本工具调用的 Windows PowerShell。安装期间 TUN 会短暂重连。成功后进入 Clash 的「订阅」页，点击右上角火焰图标「重新激活订阅」，使 Clash 从磁盘重新生成配置。
3. **登录 EasyConnect，双击 `2-双开检测.cmd`。** 看到「双开检测通过」后，试发一条 Codex 消息并打开常用的校内资源。如果还需要 Google、YouTube 等网站，单独运行 `4-可选网页分流.cmd`，然后再检测。

| 安装入口 | 适合谁 | 写入位置 |
| --- | --- | --- |
| `1-安装修复.cmd` | 固定使用一个订阅 | 仅当前订阅的独立扩展脚本 |
| `1B-多订阅安装.cmd` | 经常切换订阅 | Clash 的全局扩展 `profiles\Script.js`，每次加载兼容配置时生成专用路由 |

两种模式默认都只给 `chatgpt.com`、`openai.com` 和它们的子域添加 DNS 规则。**网页分流默认关闭。** 多订阅模式不会逐一修改订阅原文，也不会强行开启虚拟网卡。安装完成后无需常驻脚本或每天重复安装。

| 其他入口 | 用途 |
| --- | --- |
| `2-双开检测.cmd` | 只读检查扩展、地址池、运行时路由、DNS、匿名 HTTPS 和学校选路 |
| `3-一键还原.cmd` | 撤回本工具安装的网页及 OpenAI 规则，恢复原扩展和匹配的虚拟路由 |
| `4-可选网页分流.cmd` | 先安装基础修复，再按需为下方列出的 33 个域名及其子域增加一条 DNS 规则 |
| `5-撤回网页分流.cmd` | 仅移除可选网页规则，保留 OpenAI 和虚拟路由修复 |

**Windows 提示脚本被阻止时**，请先核对来源和代码。如果下载的 ZIP 带有网络标记，可在 ZIP「属性」中查看「解除锁定」，然后重新解压。不要关闭防病毒软件或永久放宽 PowerShell 执行策略。受组织管理的电脑请联系管理员。参见[微软的执行策略说明](https://learn.microsoft.com/zh-cn/powershell/module/microsoft.powershell.core/about/about_execution_policies?view=powershell-5.1)。

## 旧版升级或切换安装模式

老版修复绑定安装时的订阅，换订阅后可能出现 DNS 规则还在、29 条专用路由却缺失的情况。

- **继续用原订阅**可直接使用新版的检测和还原入口。旧的单订阅备份仍能识别。
- **要换成多订阅模式**，先断开 EasyConnect，运行 `3-一键还原.cmd`，再运行 `1B-多订阅安装.cmd`。反向切换同理。两种模式不能叠加安装。完整还原后如仍需要网页分流，请再运行 4。
- **已有其他工具的修复**时，检测能识别部分等效配置。请用原工具撤回后再安装，避免两套规则互相覆盖。

## 可选网页分流

这个选项适合双开后国内网站正常，但 Chrome 访问 Google、YouTube 等失败的情况。它只设置 Windows DNS 策略，保留浏览器安全设置、证书校验和系统代理。它也适用于其他使用系统 DNS 的应用，**不涵盖所有境外网站**。浏览器自定义的[安全 DNS](https://support.google.com/chrome/answer/10468685?hl=zh-Hans)或独立代理可能使用另一条路径。

<details>
<summary>展开完整清单（33 个域名及其子域）</summary>

- Google 区域站点和资源　`google.com`、`google.com.hk`、`google.com.tw`、`google.com.sg`、`google.co.jp`、`google.co.uk`、`google.ca`、`gstatic.com`、`googleapis.com`、`googleusercontent.com`、`ggpht.com`
- YouTube　`youtube.com`、`youtube-nocookie.com`、`youtu.be`、`ytimg.com`、`googlevideo.com`
- 维基百科及其他服务　`wikipedia.org`、`wikimedia.org`、`huggingface.co`、`hf.co`、`perplexity.ai`
- 社交网站和资源　`x.com`、`twitter.com`、`twimg.com`、`t.co`、`facebook.com`、`fbcdn.net`、`instagram.com`、`cdninstagram.com`、`reddit.com`、`redd.it`、`redditstatic.com`、`redditmedia.com`

</details>

启用后可以按 `Ctrl+Shift+R` 刷新之前报错的页面。运行 2 会额外检查 Google 和 YouTube 的系统选路与 HTTPS 响应。已打开的网页可能暂时保留旧连接。系统测试通过后仍遇到问题，请检查浏览器实际报错、扩展及节点状态。

## 适用条件

- 原始双开实测环境为 64 位 Windows 11、Clash Verge Rev 2.6.0、Mihomo 1.19.35、深信服 EasyConnect 7.6.7。依赖 Windows PowerShell 5.1 和系统自带的 `curl.exe`。普通用户无需安装 Node.js 或 Python。
- 使用安装版 Clash Verge Rev 的默认数据目录、标准 `verge-mihomo` 内核和 Meta Tunnel 网卡。当前配置开启 DNS，使用 `fake-ip` 与 `198.18.0.1/16` 地址池，开启自动路由，且没有其他自定义路由或排除网段。
- 目标扩展需为空白或默认模板。遇到自定义目标脚本、含糊的文件映射、冲突的 DNS 策略时，工具会停止。不要为了运行工具删除自己的配置。
- **多订阅模式也有条件。** 全局脚本在加载时检查地址池和已有路由，跳过不符合条件的配置。订阅自己的扩展还可能进一步修改结果。切换后请用 2 核对。Windows DNS 规则会一直存在，切到其他地址池前请先还原。
- 只处理这组 IPv4 虚拟路由和指定域名。其他学校、不同 VPN 策略、失效节点、网站风控或账号权限问题不保证适用。

## 怎样判断修好了

| 检测项 | 正常结果 |
| --- | --- |
| 虚拟路由 | 29 条专用路由与原默认路由均在，重新激活订阅后「已生成专用路由配置」为 True |
| `198.18.0.2`、`chatgpt.com`、`api.openai.com` | 走 Meta |
| `www.nnu.edu.cn`、`lib.nnu.edu.cn` | 双开时走 EasyConnect |
| Codex、OpenAI API | 匿名请求通常返回 `401`，表明服务器已收到未携带凭据的请求 |
| 南师大官网、启用网页分流后测试的 Google 和 YouTube | 通常返回 `200` 或重定向 |

只看到「基础连接通过」表示没有全程检测到校园 VPN。若运行路由齐全但生成配置未载入，请先断开校园 VPN，在订阅页点击「重新激活订阅」，再检测。遇到证书错误时请保留证书校验。

## 为什么只改路由还不够

1. **虚拟地址被校园 VPN 接走。** 实测 EasyConnect 给 `198.18.0.0/16` 添加了 16 条更具体的路由。[扩展脚本](src/NNU.js) 保留 Clash 的原 IPv4 默认路由，为 `198.18.0.2` 添加主机路由，再用 28 条前缀覆盖 `198.18.0.4` 至 `198.18.255.255`。学校下发的路由保持不变。
2. **系统优先询问校园 DNS。** 登录后，实测 Meta 网卡也优先使用校园 DNS。应用拿到真实 IP 时便不会命中虚拟路由。[DNS 脚本](src/Dns.ps1) 通过 Windows NRPT 把指定域名交给 `198.18.0.2`。学校域名继续按系统原有方式解析。

程序通过本机命名管道读取和更新 TUN，核对 Windows 路由。它不改订阅原文、校园 VPN 客户端、证书信任或系统代理。添加和移除 DNS 规则时会刷新系统 DNS 缓存。

相关资料见 [Clash Verge Rev 扩展机制](https://www.clashverge.dev/guide/extend.html)、[Mihomo TUN 配置](https://wiki.metacubex.one/config/inbound/tun/)、[Mihomo DNS 配置](https://wiki.metacubex.one/config/dns/) 和 [Windows 名称解析策略表](https://learn.microsoft.com/en-us/windows-server/networking/dns/name-resolution-policy-table)。

## 如何还原

先断开 EasyConnect，再双击 `3-一键还原.cmd`。如已开启网页分流，Windows 可能分别提示确认两次。若只需撤回网页分流，单独运行 5 即可。若管理接口不可用，可从托盘完全退出 Clash 后重试还原。

- 安装编号和扩展原始字节保存在 `%LOCALAPPDATA%\NNU-Clash-Verge-Fix\state.json`，完整还原后自动清理。还原前请保留备份和工具。
- 规则名为 `NNU-Clash-Verge-OpenAI-v1` 与可选的 `NNU-Clash-Verge-Web-v1`。工具会逐一核对规则名、安装编号、命名空间及 DNS 地址。如果缺少安装记录，确认规则来源后才可按提示输入 `DNS` 单独撤回对应的全机策略。之后仍需回到原账号核对扩展文件。
- 如果安装后编辑过扩展，工具会保留编辑和备份。请先保存自己的改动，核对备份的 `Script` 字段和当前扩展。发生断电或中途关闭时，请先执行还原。

## 隐私与测试

脚本在本机读取配置索引、必要的网络设置及运行状态。网络检测使用匿名 HTTPS 请求，不需要校园密码、Cookie 或 API Key。工具不上传订阅或日志。反馈问题时请只提供版本、检测项和错误码，不要上传完整 YAML、订阅链接或账号信息。

原始故障机在重新激活订阅并重连校园 VPN 后，三轮 Codex 和 OpenAI API 共六次匿名请求均返回 `401`，南师大官网三次返回 `200`。启用网页分流后，同一台电脑的 Chrome 成功执行 Google 搜索，并打开 YouTube、ChatGPT、百度和南师大官网。这些结果不能证明全部网站或其他电脑均可用，也不验证数据库登录或下载权限。

开发者可在仓库根目录运行以下离线测试。

```powershell
powershell.exe -NoProfile -File .\tests\offline.ps1
node .\tests\routes.test.js
```

公开版安装、重复执行、切换订阅、网页分流、授权取消、冲突保护与还原使用临时文件和模拟网络测试。JavaScript 测试逐个检查 65,536 个虚拟地址。公开版只读检测和上述路由、DNS 方案另经实机验证。

本项目由社区维护，与南京师范大学、深信服、Clash Verge Rev 和 OpenAI 无官方关联。请在获准使用的网络环境内操作。

[MIT 许可证](LICENSE)
