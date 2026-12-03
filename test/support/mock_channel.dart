import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void mockChannel(
  MethodChannel channel,
  Future<Object?>? Function(MethodCall call) handler,
) {
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  messenger.setMockMethodCallHandler(channel, handler);
  addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
}
