import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void setTestWindowSize(
  WidgetTester tester,
  Size size, {
  double devicePixelRatio = 1.0,
}) {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = devicePixelRatio;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}

Future<void> emitChannelCall(
  MethodChannel channel,
  String method, [
  Object? arguments,
]) async {
  await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .handlePlatformMessage(
        channel.name,
        channel.codec.encodeMethodCall(MethodCall(method, arguments)),
        (_) {},
      );
}

Future<void> pumpFrames(
  WidgetTester tester, [
  int count = 6,
  Duration step = const Duration(milliseconds: 50),
]) async {
  for (var i = 0; i < count; i++) {
    await tester.pump(step);
  }
}
