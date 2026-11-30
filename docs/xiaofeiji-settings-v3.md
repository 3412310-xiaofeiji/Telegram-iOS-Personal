# 小飞机下一版：设置、通知诊断与真实余额显示

## 功能

- 主设置增加「小飞机」同级入口（不是「外观」内的按钮），进入原生 ItemList 页面。
- 原生页直接设置下载关闭/中档/最大及上传 Boost；默认最大、显式选择持久化、仅新任务生效的既有策略不变。
- 集中恢复升级前外观及脱敏启动诊断分享。恢复前确认，不写 JSON 原生偏好。
- 集中通知授权/注册请求、系统通知设置、原生消息通知与声音入口及实时授权状态。授权成功不代表 APNs 已送达。
- 增加已有手动 API Key 翻译的设置入口，并明确区分 ChatGPT 登录及 API 费用。
- Gram 钱包设置行展示所有已知非负真实余额，精度最多九位小数，取消原先 <=0.01 Gram 的隐藏标签门槛。未知/负值不虚构为零；保留服务端 wallet_available、最低转账额、Gasless 资格与交易校验。
- 旧可见 Horizon/HorizonChat 标题改为「小飞机」。bundle、App Group、偏好 key、存储 pin、模块等内部身份不改。

## 范围与验证

只在精确主 App bundle org.h3412310.horizonchat + group.c62c547e05ec8894.2 开启入口，官方 App 与扩展不展示。
保持 4ef0176e 启动容错/私有存储 pin 与 80308244 原生外观备份及绿白默认策略。
Tests/XiaofeijiSettings/test_settings.py 校验顶层路由、模块依赖方向、非破坏范围、通知输送源码不变；macOS 上执行生产整数余额格式化的 nil/-1/0/1/0.01 Gram ±1 等边界。
Linux 无 Swift/iOS SDK，不能替代 CI iOS 编译或真机验证。

## 推送边界

参考 Swiftgram b460f1d8948e725331b34981cc2a563aeeae97fd 的只读审计。两版已有相同 account.registerDevice 和 APNs 通知扩展链路，未定位到可直接移植的额外 Swiftgram 推送服务。此次未复制任何 Swiftgram 身份、证书、Pro 资格或后端凭据，不把已有上游链路冒称为全新推送通道。
需要本 App ID 的有效 aps-environment/profile、匹配的 App Group 与合法 APNs provider/Telegram 发送侧配置；自签包能否离线收到推送必须实测。本次不保证送达。

## 钱包边界

只修复已证明的客户端小余额展示门槛，不增加资金、不伪造额度、不越过最低交易额/手续费/后端权限。未复现用户账户的交易故障，不宣称解除余额冻结或服务端限制。
