# test/translation/providers目录索引

翻译服务与网络请求的测试。

1. [api_translation_provider_test.dart](api_translation_provider_test.dart)：验证官方翻译服务和模型适配的请求与响应契约、模型服务未填 API Key 时不带认证头，术语表命中与未命中时的请求内容，以及按思考开关的请求体：DeepSeek 发送 enabled 或 disabled、Anthropic 发送 2048 预算且最大输出不大于预算时连接前失败、OpenAI 官方不发送思考参数，以及服务菜单先列谷歌翻译与Apple系统翻译、Apple对应本机Provider且无润色Provider，以及预热地址跟随默认服务、Apple不预热。
2. [apple_translation_provider_test.dart](apple_translation_provider_test.dart)：用假原生通道验证Apple系统翻译的段落配对、错误文案与类别及取消后的输出。
3. [index.md](index.md)：索引本目录直接子文件和子目录的用途。
4. [translation_http_test.dart](translation_http_test.dart)：验证连接预热发送不含原文的 HEAD、后续翻译请求复用同一条连接，以及预热失败不抛出。
5. [unofficial_google_provider_test.dart](unofficial_google_provider_test.dart)：验证零配置Google翻译的解析、失败处理（含限流可重试）与单篇请求超时。
