# 南师大 VPN 与 Clash Verge Rev 双开修复 · Windows

单开 Clash 能上网，登录南京师范大学 EasyConnect 后 Codex 断线，或 Chrome 打不开 Google？本工具针对 Windows 上实测的虚拟路由和 DNS 冲突，保留校园 VPN 下发的路由。想让 Chrome 在登录校园 VPN 时自动分流、断开时恢复原有 Clash 规则，可在基础修复后按顺序运行 **6 和 9**。

**[下载 ZIP](https://github.com/3978742283-eng/nnu-clash-verge-fix/archive/refs/heads/main.zip)**　·　[旧版升级](#旧版升级或切换安装模式)　·　[随校园 VPN 切换](#随校园-vpn-切换)　·　[规则自动分流](#规则自动分流)　·　[旧版网页 DNS](#可选网页分流)　·　[还原](#如何还原)

> **使用前请留意**　适用于常开 Clash 虚拟网卡的个人电脑。工具会添加持续生效的 Windows 域名解析策略，影响这台电脑上使用系统 DNS 的所有用户和应用。长期关闭 TUN、换用不兼容配置或卸载 Clash 前请先还原，否则纳入规则的域名可能无法解析。

## 三步使用

1. **断开 EasyConnect。** 启动 Clash Verge Rev，选好订阅，打开虚拟网卡与自动路由。确认只开 Clash 时 ChatGPT 和 Codex 能用。
2. **完整解压 ZIP，下面两个安装入口二选一。** 按 Windows 提示确认本工具调用的 Windows PowerShell。安装期间 TUN 会短暂重连。成功后进入 Clash 的「订阅」页，点击右上角火焰图标「重新激活订阅」，使 Clash 从磁盘重新生成配置。
3. **登录 EasyConnect，双击 `2-双开检测.cmd`。** 看到「双开检测通过」后，试发一条 Codex 消息并打开常用的校内资源。如需浏览器自动识别校园连接，先断开 EasyConnect，按[随校园 VPN 切换](#随校园-vpn-切换)操作。

| 安装入口 | 适合谁 | 写入位置 |
| --- | --- | --- |
| `1-安装修复.cmd` | 固定使用一个订阅 | 仅当前订阅的独立扩展脚本 |
| `1B-多订阅安装.cmd` | 经常切换订阅 | Clash 的全局扩展 `profiles\Script.js`，每次加载兼容配置时生成专用路由 |

两种模式默认都只给 `chatgpt.com`、`openai.com` 和它们的子域添加 DNS 规则。**网页分流默认关闭。** 多订阅模式不会逐一修改订阅原文，也不会强行开启虚拟网卡。基础修复不需要额外常驻程序。只有选项 9 会随 Clash 启动本地切换程序。

| 其他入口 | 用途 |
| --- | --- |
| `2-双开检测.cmd` | 只读检查扩展、地址池、运行时路由、DNS、匿名 HTTPS 和学校选路 |
| `3-一键还原.cmd` | 撤回本工具安装的网页及 OpenAI 规则，恢复原扩展和匹配的虚拟路由 |
| `4-可选网页分流.cmd` | 先安装基础修复，再按需为下方列出的 33 个域名及其子域增加一条 DNS 规则 |
| `5-撤回网页分流.cmd` | 仅移除选项 4 的网页 DNS 规则，保留 OpenAI 和虚拟路由修复 |
| `6-规则自动分流.cmd` | 安装常开校园 PAC。若需要随 VPN 切换，请接着运行 9 |
| `7-撤回自动分流.cmd` | 撤回选项 9 和 6，保留基础修复 |
| `8-查询网站分流.cmd` | 显示当前分流状态，启用 PAC 时查询网站走向，不访问目标网站 |
| `9-随校园VPN切换.cmd` | 选项 6 后按需安装。只在校园网卡和学校路由就绪时启用校园例外 |
| `10-撤回自动切换.cmd` | 仅撤回选项 9，恢复 6 的常开 PAC 模式 |

**Windows 提示脚本被阻止时**，请先核对来源和代码。如果下载的 ZIP 带有网络标记，可在 ZIP「属性」中查看「解除锁定」，然后重新解压。不要关闭防病毒软件或永久放宽 PowerShell 执行策略。受组织管理的电脑请联系管理员。参见[微软的执行策略说明](https://learn.microsoft.com/zh-cn/powershell/module/microsoft.powershell.core/about/about_execution_policies?view=powershell-5.1)。

## 旧版升级或切换安装模式

老版修复绑定安装时的订阅，换订阅后可能出现 DNS 规则还在、29 条专用路由却缺失的情况。

- **继续用原订阅**可直接使用新版的检测和还原入口。旧的单订阅备份仍能识别。
- **要换成多订阅模式**，先断开 EasyConnect，运行 `3-一键还原.cmd`，再运行 `1B-多订阅安装.cmd`。反向切换同理。两种模式不能叠加安装。启用了选项 6 时，还原前须从托盘退出 Clash，重新安装前须重开。完整还原后可再选 4 或 6。
- **已有其他工具的修复**时，检测能识别部分等效配置。请用原工具撤回后再安装，避免两套规则互相覆盖。

## 随校园 VPN 切换

**想在断开学校 VPN 后恢复 Clash 原规则，选 6 再选 9。** 选项 9 默认关闭。已安装本项目选项 6 的用户可以从第 2 步开始。

1. 先完成 1 或 1B 和订阅重新激活。若已装 4，先运行 5 撤回旧网页 DNS。
2. 断开 EasyConnect，在系统托盘右键**退出** Clash Verge。仅关闭窗口不会退出。
3. 没有校园 PAC 时先运行 `6-规则自动分流.cmd`。保持 Clash 退出，双击 `9-随校园VPN切换.cmd`。如果 9 未装成功，请看窗口提示。此前已装的 6 仍可单独使用或通过 7 撤回。
4. 重开 Clash，保持**规则模式、虚拟网卡和自动路由开启**，**系统代理总开关和系统代理守卫关闭**。保留 PAC 内容和启动脚本。之后只需按平时的方式登录或断开 EasyConnect。
5. 在登录前、登录后、断开后分别运行 `2-双开检测.cmd`。刚切换时等几秒。运行 8 可以查询当前模式。

| 本机状态 | 此时新建的网页连接 |
| --- | --- |
| EasyConnect 未打开、仅打开未登录、没有校园路由或已断开 | 关闭校园例外，按现有 TUN、订阅和系统路由处理。包括学校和数据库网站 |
| 校园网卡和路由已就绪，Clash 校验通过 | 启用选项 6 的 PAC。学校和数据库交给 Windows 选路，其他普通网站交给 Clash |
| 发现其他系统代理或不同的 PAC | 保留现有设置，运行 2 查看提示 |
| 从托盘正常退出 Clash | 撤下程序自己设置且仍匹配的 PAC，结束切换程序 |

程序查看深信服 SSL VPN 虚拟网卡的状态和可用 IPv4 地址，核对 `202.119.108.140` 或 `202.119.108.15` 的最佳路由是否指向该网卡。判断只查本机路由表，无需访问这两个 IP。网络地址变化时重新检测，平时约每 3 秒复核。学校修改网段、客户端更改网卡名称或登录状态与路由不同步时，程序可能无法判断，请用 2 复核。

[切换组件](src/Switch.ps1)校验[源码](src/CampusSwitch.cs)，使用 Windows 自带的 64 位 .NET Framework C# 编译器在本机生成程序。Clash 通过[启动脚本](https://github.com/clash-verge-rev/clash-verge-rev/blob/v2.6.0/src-tauri/src/utils/init.rs)加载它。程序只访问本机 Clash 提供的 PAC 地址，校验服务归属、PAC 内容和端口后，使用 [Windows 代理选项](https://learn.microsoft.com/en-us/windows/win32/api/wininet/ns-wininet-internet_per_conn_optionw)切换当前用户的自动配置脚本。不会新增 Windows 开机启动项、服务或计划任务。检测器不记录浏览历史，不需要学校账号和密码。

**兼容条件**　只使用空闲的 Clash 启动脚本位置，要求系统代理守卫关闭，Windows PowerShell 5.1 启动时允许执行本地脚本。当前版本不支持包含空格或特殊字符的组件安装路径。启动脚本已经有其他用途、缺少编译器或执行策略不适用时，请保留原设置。不要为此关闭系统安全功能。

**更新与撤回**　先断开 EasyConnect 并退出 Clash。只运行 10 会恢复 6 的常开 PAC 模式。要更新校园清单，请编辑 `Campus.txt`，依次运行 10、6、9，最后重开 Clash。运行 7 可撤回 9 和 6，保留基础修复。运行 3 可一并还原基础修复。选项 9 只切换网页 PAC，基础修复的 TUN 专用路由和 OpenAI 解析策略持续生效。

异常关机或程序意外中断后，如果 Windows 仍显示失效的本机地址，请先在校园 VPN 断开时重开 Clash，等几秒后运行 2。仍有冲突时，请核对代理来源和备份，保留其他应用设置。

## 规则自动分流

**仅运行选项 6 会保持校园例外常开。** Chrome、Edge 及遵循 Windows 自动代理的应用收到 [Clash Verge Rev 提供的本机 PAC](https://www.clashverge.dev/guide/bypass.html) 后，按下表选择路径。安装 1 或 1B 不会自动启用这个功能。

| 访问目标 | PAC 返回结果 | 后续处理 |
| --- | --- | --- |
| 南师大、图书馆、知网、万方、维普、JSTOR、Web of Science、ScienceDirect 等 | `DIRECT` | 交给 Windows。EasyConnect 已连接且有匹配路由时走校园 VPN |
| 回环地址、局域网、单标签主机名 | `DIRECT` | 保留系统选路 |
| 其他普通公网网站，包括旧清单外的新网站 | `PROXY 127.0.0.1:%mixed-port%` | Clash 自动代入本机混合端口，再按当前规则和策略组直连、代理或拦截 |

1. 已运行 1 或 1B 并重新激活订阅后，确认基础修复能用。保持「规则」模式、虚拟网卡、自动路由开启。**断开 EasyConnect**。若曾用 4 安装网页 DNS，先运行 5。
2. 从右下角系统托盘右键退出 Clash Verge，双击 `6-规则自动分流.cmd`，只使用 6 时重开 Clash，系统代理将打开并使用 PAC 模式。需要随 VPN 切换时先运行 9 再重开。已有其他代理或自定义 PAC 时工具会停下，避免覆盖现有配置。
3. 运行 2 检查本机代理、端口、脚本和 Windows 的实际判断。再登录校园 VPN，重跑 2 查看学校和数据库的 IPv4 选路。原有网页可按 `Ctrl+Shift+R` 刷新。
4. 运行 8 可输入网站名或网址。查询只使用协议和主机名，不访问你输入的网站。若要查看最终命中的直连或代理规则，请在打开网页后查看 Clash 的「连接」页。

[Campus.txt](Campus.txt) 依据[南京师范大学图书馆数据库导航](https://lib.nnu.edu.cn/wxzy/sjkdh.htm)及机构登录入口整理。当前包含 166 条域名或 IP 规则，覆盖整理时记录的 153 个不同数据库入口主机或 IP，另含关联入口和常见跳转域名。同一平台可能有多条规则。**普通网站无需添加**。如图书馆新增数据库或切换登录域名，将对应主机名按行加入文件，断开校园 VPN，退出 Clash，单用 6 时重新运行 6，已启用 9 时依次运行 10、6、9，最后重开。域名包含子域，IP 精确匹配。仅填写受信任的具体域名或 IPv4，避免添加公共后缀或共享服务的根域名。

PAC 只决定应用先交给谁。仅使用 6 时，断开 EasyConnect 后校园例外随系统路由处理。启用 9 后，断开时校园例外一并关闭。它不改变学校下发的路由，也不强制绑定物理网卡。实际出口可能受 DNS 缓存、IPv6、VPN 策略、浏览器扩展和已有长连接影响。自行指定代理或不使用 Windows PAC 的软件不在该选项范围内。平台登录、机构识别和全文权限仍由学校及数据库提供商决定。

## 可选网页分流

**旧版 DNS 方案保留为选项 4。** 只需要指定域名走 Clash DNS 时可用。不与选项 6 叠加。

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
- 基础修复只处理这组 IPv4 虚拟路由和指定域名。选项 6 额外要求默认的 Clash PAC 模板、此前未启用系统代理、代理主机为 `127.0.0.1`，并使用 Windows 默认用户设置。其他学校、不同 VPN 策略、失效节点、网站风控或账号权限问题不保证适用。

## 怎样判断修好了

| 检测项 | 正常结果 |
| --- | --- |
| 虚拟路由 | 29 条专用路由与原默认路由均在，重新激活订阅后「已生成专用路由配置」为 True |
| `198.18.0.2`、`chatgpt.com`、`api.openai.com` | 走 Meta |
| `www.nnu.edu.cn`、`lib.nnu.edu.cn` | 双开时走 EasyConnect |
| Codex、OpenAI API | 匿名请求通常返回 `401`，表明服务器已收到未携带凭据的请求 |
| 南师大官网、选项 4 的 Google 和 YouTube、选项 6 的 Google、Python 文档和百度 | 通常返回 `200` 或重定向 |
| 选项 9 的状态 | 断开时提示校园例外已关闭，连接且路由就绪后提示正在使用校园例外 |
| 选项 6 或 9 正在使用 PAC 时 | 校园和本地地址交给系统，普通网页交给 Clash |
| 选项 6 的数据库路由 | 登录成功后，知网、JSTOR、Web of Science、ScienceDirect 的 IPv4 路由应指向 EasyConnect |

只看到「基础连接通过」表示没有全程检测到校园 VPN。若运行路由齐全但生成配置未载入，请先断开校园 VPN，在订阅页点击「重新激活订阅」，再检测。遇到证书错误时请保留证书校验。

## 为什么只改路由还不够

1. **虚拟地址被校园 VPN 接走。** 实测 EasyConnect 给 `198.18.0.0/16` 添加了 16 条更具体的路由。[扩展脚本](src/NNU.js) 保留 Clash 的原 IPv4 默认路由，为 `198.18.0.2` 添加主机路由，再用 28 条前缀覆盖 `198.18.0.4` 至 `198.18.255.255`。学校下发的路由保持不变。
2. **系统优先询问校园 DNS。** 登录后，实测 Meta 网卡也优先使用校园 DNS。应用拿到真实 IP 时便不会命中虚拟路由。[DNS 脚本](src/Dns.ps1) 通过 Windows NRPT 把指定域名交给 `198.18.0.2`。学校域名继续按系统原有方式解析。

基础修复通过本机命名管道读取和更新 TUN，核对 Windows 路由。它不改订阅原文、校园 VPN 客户端、证书信任或系统代理。只有可选的 6 和 9 会接管当前用户的自动代理配置。添加和移除 DNS 规则时会刷新系统 DNS 缓存。

相关资料见 [Clash Verge Rev 扩展机制](https://www.clashverge.dev/guide/extend.html)、[Mihomo TUN 配置](https://wiki.metacubex.one/config/inbound/tun/)、[Mihomo DNS 配置](https://wiki.metacubex.one/config/dns/) 和 [Windows 名称解析策略表](https://learn.microsoft.com/en-us/windows-server/networking/dns/name-resolution-policy-table)。

## 如何还原

先断开 EasyConnect。如启用了 6，请从托盘完全退出 Clash。双击 `3-一键还原.cmd` 后重开 Clash。已开启旧版网页 DNS 时，Windows 可能分别提示确认两次。单独撤回 4 请运行 5，单独撤回 9 请退出 Clash 后运行 10，撤回 6 和 9 请退出 Clash 后运行 7。若管理接口不可用，可从托盘完全退出 Clash 后重试还原。

- 选项 9 在选项 6 的基础上将 `enable_system_proxy` 设为关闭，绑定 `startup_script`。生成的程序、启动脚本、校验记录和当前状态在 `%LOCALAPPDATA%\NNU-Clash-Verge-Fix\Switch`。请保留到撤回完成。
- 选项 6 仅更改当前用户 `verge.yaml` 中的 `enable_system_proxy`、`proxy_auto_config` 和 `pac_file_content`。备份 `%LOCALAPPDATA%\NNU-Clash-Verge-Fix\pac-v1.json` 只含原始 PAC 模板和校验信息。若脚本已被另行编辑，工具会保留文件并提示。

- 安装编号和扩展原始字节保存在 `%LOCALAPPDATA%\NNU-Clash-Verge-Fix\state.json`，完整还原后自动清理。还原前请保留备份和工具。
- 规则名为 `NNU-Clash-Verge-OpenAI-v1` 与可选的 `NNU-Clash-Verge-Web-v1`。工具会逐一核对规则名、安装编号、命名空间及 DNS 地址。如果缺少安装记录，确认规则来源后才可按提示输入 `DNS` 单独撤回对应的全机策略。之后仍需回到原账号核对扩展文件。
- 如果安装后编辑过扩展，工具会保留编辑和备份。请先保存自己的改动，核对备份的 `Script` 字段和当前扩展。发生断电或中途关闭时，请先执行还原。

## 隐私与测试

脚本在本机读取配置索引、必要的网络设置及运行状态。网络检测使用匿名 HTTPS 请求，不需要校园密码、Cookie 或 API Key。工具不上传订阅或日志。反馈问题时请只提供版本、检测项和错误码，不要上传完整 YAML、订阅链接或账号信息。

原始故障机在重新激活订阅并重连校园 VPN 后，三轮 Codex 和 OpenAI API 共六次匿名请求均返回 `401`，南师大官网三次返回 `200`。启用选项 4 的网页 DNS 后，同一台电脑的 Chrome 成功执行 Google 搜索，并打开 YouTube、ChatGPT、百度和南师大官网。这些结果不能证明全部网站或其他电脑均可用，也不验证数据库登录或下载权限。

另一次测试在同一台电脑上运行选项 9 使用的切换程序。登录南师大 EasyConnect 后，Chrome 打开了 Google 和图书馆，知网、JSTOR 和 Web of Science 显示学校机构名称。断开后保持 Clash 与 Chrome 运行，Windows 自动配置脚本已关闭。新建连接中，Google、JSTOR、Web of Science、MDN、BBC 和 ScienceDirect 经 TUN 命中代理策略，百度、图书馆和两个知网主机命中直连。具体结果取决于自己的订阅规则。

Web of Science 断开后首次跳转报错，刷新后进入检索页。ScienceDirect 停留在验证页，仅核实了网络选路。已有 Cookie 可能让网页继续显示机构名，请结合实际连接判断。未测试全文下载。

开发者可在仓库根目录运行以下离线测试。

```powershell
powershell.exe -NoProfile -File .\tests\offline.ps1
powershell.exe -NoProfile -File .\tests\switch.ps1
node .\tests\routes.test.js
node .\tests\pac.test.js
```

安装、重复执行、切换订阅、网页分流、授权取消、冲突保护与还原使用临时文件和模拟网络测试。切换测试在临时目录编译源码，覆盖网卡与路由、端口变化、策略冲突、PAC 校验以及撤回顺序，不启动实际切换程序。JavaScript 测试逐个检查 65,536 个虚拟地址，并检查 PowerShell 生成的 PAC 对导航入口、普通网站、相似域名和局域网的判断。公开版只读检测和上述路由、DNS 方案另经实机验证。

本项目由社区维护，与南京师范大学、深信服、Clash Verge Rev 和 OpenAI 无官方关联。请在获准使用的网络环境内操作。

[MIT 许可证](LICENSE)
