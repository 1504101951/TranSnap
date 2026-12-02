# lib/src/translation/providers目录索引

各翻译服务的配置、选择、协议与响应适配。

1. [api_translation_provider.dart](api_translation_provider.dart)：适配官方翻译服务与语言模型的HTTP和流式响应。
2. [apple_translation_provider.dart](apple_translation_provider.dart)：经原生通道调用Apple系统翻译，负责段落配对、取消与错误分类。
3. [index.md](index.md)：索引本目录直接子文件和子目录的用途。
4. [model_result.dart](model_result.dart)：校验并解析模型返回的段落对应结果。
5. [provider_selection.dart](provider_selection.dart)：按已提交偏好选择翻译服务并提取对应历史模型信息。
6. [service_config.dart](service_config.dart)：定义翻译服务协议、模型、端点和非机密配置。
7. [translation_http.dart](translation_http.dart)：提供翻译请求共用的 HTTP 客户端与连接预热，复用与服务之间的连接。
8. [unofficial_google_provider.dart](unofficial_google_provider.dart)：适配零配置Google翻译请求和返回结果。
