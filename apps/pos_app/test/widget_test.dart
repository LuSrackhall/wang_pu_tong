import 'package:flutter_test/flutter_test.dart';
import 'package:pos_app/main.dart';

void main() {
  testWidgets('应用可启动并显示首页', (WidgetTester tester) async {
    await tester.pumpWidget(const WangPuTongApp());
    expect(find.text('旺铺通'), findsOneWidget);
  });
}
