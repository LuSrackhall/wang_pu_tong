import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pos_app/app/app.dart';

void main() {
  testWidgets('应用可启动并显示收银首页', (WidgetTester tester) async {
    await tester.pumpWidget(const ProviderScope(child: WangPuTongApp()));
    await tester.pumpAndSettle();

    expect(find.text('收银'), findsWidgets);
    expect(find.text('收银功能将在后续任务中实现'), findsOneWidget);
  });
}
