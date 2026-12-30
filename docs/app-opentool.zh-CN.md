# 第三方 App 通过本机 HTTP 提供 OpenTool

Windows 和 macOS 使用同一套接口。App 启动并持有自己的 OpenTool HTTP Server，Desktop 通过 Gateway 将已授权的函数提供给 ToolKit 客户端。AppKit 注册参数里的 `opentoolServers` 用于查找和启动 Daemon 已安装的服务；App 自己启动的服务使用下面的注册流程。

## 注册和调用

1. App 在 `127.0.0.1` 上监听系统分配的 TCP 端口，使用标准 OpenTool 的 `GET /version`、`GET /load`、`POST /call`、`POST /streamCall`。这些路径相对于 `rpc.basePath`，默认是 `/opentool`。
2. App 通过 `POST /appkit/register` 获取 token，用它连接 `GET /appkit/subscribe`，收到 SSE 的 `welcome` 后开始登记。已经使用 AppKit 的 UI 复用自己的订阅，每次重连都使用当前订阅的凭据。
3. 为本次订阅生成 32 字节的密码学随机数，编码为 64 个小写十六进制字符作为 `callbackKey`。在服务端启用该密钥，随后向本机 Gateway 的 `POST /appkit/opentool/register` 提交下列 JSON。HTTP 请求头携带 `Authorization: Bearer <当前 AppKit token>` 和 `Content-Type: application/json`。

```json
{
  "bundleId": "com.example.vitul",
  "name": "Vitul Example",
  "version": "0.1.0",
  "port": 52140,
  "callbackKey": "<本次订阅的 64 个小写十六进制字符>",
  "rpc": {
    "protocol": "opentool",
    "version": 2,
    "basePath": "/opentool",
    "discovery": "runtime"
  }
}
```

Desktop 固定连接 `127.0.0.1:<port>`。每条新 HTTP/1.1 连接先发送 `HEAD /opentool/version` 和 `X-AgentOS-Challenge`。服务用下式计算证明，返回 HTTP 204 和 `X-AgentOS-Proof` 响应头，保持连接。如果已有 OpenTool 服务启用了 Bearer 认证，将这个 HEAD 处理器放在认证中间件之前。

```text
proof = lowercaseHex(HMAC-SHA256(key = ASCII(callbackKey), message = ASCII(challenge)))
```

Desktop 校验成功后在同一 TCP 连接上调用 OpenTool，使用 `Authorization: Bearer <callbackKey>`。服务须验证该凭据。普通调用按 OpenTool 契约传输 JSON，流式响应为 SSE。AppKit token 只用于本机 Gateway，回调密钥仅在内存中保存。App 应连接受信任的本机 Gateway，订阅结束后立即停用旧密钥，并在重新订阅后用新密钥注册。若 UI 和服务在不同进程中运行，通过 App 自己受保护的 IPC 同步会话状态。

Gateway 验证订阅、版本和 schema 后，返回 HTTP 200 和 `{"toolId":"app:com.example.vitul"}`。支持 OpenTool schema 1.0.0 和 1.1.0。AppKit 订阅断开时工具立即下线；单独结束回调服务时，Desktop 通过定期版本检查发现断连。即使另一个进程接管了原端口，也必须通过连接身份校验才能收到函数参数。

## 用户授权与 ToolKit

在 **OpenTool → 应用工具** 中确认 App，再逐项启用函数，或使用卡片上的总开关。本机持有效凭据的 Harness 和普通 AppKit 客户端均可通过 `GET /toolkit/list` 发现该工具，使用 `/toolkit/{toolId}/load`、`/call` 和 `/streamCall` 调用。App 函数无需由 Daemon 安装或启动。直接远程连接无法发现或调用这些 App 工具。

授权按 App 自报的 bundle ID 和函数名保存，对本机调用方共享。回调验证用于确认本次注册的服务实例，不能验证应用对 bundle ID 的签名归属。已确认的 App 更新后，仍存在的同名函数保留授权，新函数默认关闭，移除的函数需要在重新加入后再次授权。撤销授权会关闭该函数进行中的回调连接。AppKit 工具事件会通知订阅方重新加载列表。

## 运行 Rust 示例

启动 Desktop 后，在项目根目录运行以下命令。示例在 macOS 和 Windows 上使用同一份代码，默认 Gateway 地址为 `http://127.0.0.1:8888`，可用 `AGENTOS_API_URL` 指定开发环境的回环端口。

```shell
cargo run --manifest-path examples/vitul_app_opentool/Cargo.toml
```

在「应用工具」中确认 `com.example.vitul` 并开启 `greet`。示例的 HTTP 路由和会话认证见 [callback.rs](../examples/vitul_app_opentool/src/callback.rs)，AppKit 订阅和注册见 [appkit.rs](../examples/vitul_app_opentool/src/appkit.rs)。已有 Vitul 项目可以复用其 OpenTool router 和业务对象，业务权限检查应覆盖所有调用入口。

运行 `flutter test test/services/opentool test/apps/opentool` 验证注册、函数授权、调用与页面行为。跨进程测试需要将 `AGENTOS_APP_OPENTOOL_TEST_EXAMPLE` 设置为已构建的示例可执行文件绝对路径，Windows 使用 `.exe`。如已安装 Harness 前后端依赖，可另设置 `AGENTOS_HARNESS_TEST_DART` 和 `AGENTOS_HARNESS_TEST_NODE` 执行相应的客户端测试。
