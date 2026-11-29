# 用本机 AI 客户端控制 CuePip

这是**由外部 AI 调用 CuePip** 的 MCP 服务，和应用里用于生成闪卡的「AI 服务」设置相互独立。外部客户端不必配置应用的模型或 API Key。服务使用 [MCP stdio](https://modelcontextprotocol.io/specification/2025-11-25/basic/transports)，无需 Node、Python 或网络监听端口。

## 连接

1. 把当前版本放到固定位置（例如 ~/Applications/CuePip.app），启动一次。在「设置 → 数据 → MCP → 本机 AI 访问」选「仅读取」或「读取与操作」。新安装默认关闭；调整立即生效。
2. 在 Codex CLI 注册；已经接入则不用重复操作：

   ```sh
   codex mcp add lingovault -- "$HOME/Applications/CuePip.app/Contents/Helpers/lingovault-mcp"
   codex mcp get lingovault
   ```

   重新打开 Codex 或开始新的会话，查看 MCP 工具。若应用移到其他目录，按新的绝对路径更新注册。
3. Claude Code：只在需要时执行。其他支持本地 stdio 的客户端可在应用同一设置页点「复制 MCP 客户端配置」，将其中的服务合并到已有配置，而不是覆盖整个文件。

   ```sh
   claude mcp add --scope user --transport stdio lingovault -- "$HOME/Applications/CuePip.app/Contents/Helpers/lingovault-mcp"
   ```

仅接受远程 URL 的网页端助手不适用。本服务不会把本机接口发布到公网。

## 试一试

- 「用 lingovault 查看当前词库有多少张卡、几张到期。」（只返回数量，不读卡片正文。）
- 「查我的日语语法卡里有没有『ながら』，找到了就给我看背面。」
- 「把这篇文章整理成五张日语语法卡，先预览，等我确认后再入库。」
- 「把这个灵感记进收件箱。」或「打开我的日语语法复习页。」

| 工具 | 用途 |
| --- | --- |
| get_status | 全库数量、新卡、到期、待整理数和当前页面 |
| list_collections | 内置分类、保存的视图及其 UUID |
| search_cards / get_card | 按文字、分类、内容类型、标签或视图分页搜索，按 UUID 获取完整卡片 |
| list_inbox / capture_note | 分页看收件箱摘要，或记下原文及来源标题 |
| add_cards | 每批 1–50 张；默认只预览，commit: true 才写入；同一分类的重复正面跳过，不覆盖 |
| create_collection | 新建并选中一个命名视图；仅填名称会生成同名标签，不复制卡片 |
| open_view | 打开今天、收件箱、词库、复习或统计；其中今天、词库和复习可选范围 |
| open_studio | 把文本送入制卡工作室供人查看；本操作不调用模型、不写入词库 |

例如 `add_cards` 参数：
```json
{"cards":[{"front":"〜ながら","back":"一边……一边……","track":"japanese","kind":"grammar","topic":"JLPT/N4"}],"commit":false}
```
确认后用相同卡片并设 `commit:true`。视图可通过 `view_id` 指定；写入前会检查分类/类型并附上视图的标签。一次调用中有无效卡片，整批都不写入。

## 数据与权限

- 客户端启动随应用打包的小程序。握手、列工具不需要打开应用；首次实际调用会连接已有实例，必要时启动安装版。**只有应用进程读写 SwiftData**；已打开的界面和 MCP 使用同一词库。
- 关闭会拒绝访问；只读允许查询和制卡预览；读取与操作允许新增和导航。没有删除、设置密钥、运行命令、任意读取文件、代替用户评分的工具。访问设置按本机账户生效，而非每客户端独立授权。只应连接你信任的客户端。
- 传输使用当前用户独占目录的 Unix socket，校验对端 UID，限制并发、帧长度及超时。数据是否发送给外部模型仍取决于 **AI 客户端**；应用不记录请求正文。设置页只显示最后一个成功的工具名。
- 要撤销：在应用内关闭本机 AI 访问；也可执行 `codex mcp remove lingovault`。旧会话若未刷新，重新启动客户端。出现占用时，退出重复实例、保留当前安装版，然后在设置页选择重试。

**从 LingoVault 更新**：应用名改为 CuePip；MCP 客户端中的注册名仍可用 `lingovault`。如果旧配置指向 `LingoVault.app`，请更新到新应用内的 `Contents/Helpers/lingovault-mcp`，而不是同时运行两份应用。
