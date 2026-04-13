import 'package:flutter_test/flutter_test.dart';
import 'package:picabobook/data/app_data.dart';
import 'package:picabobook/main.dart';

void main() {
  testWidgets('App renders bottom navigation', (WidgetTester tester) async {
    final store = AppDataStore()..seedMockData();
    await tester.pumpWidget(PicabobookApp(store: store));

    expect(find.text('picabobook'), findsOneWidget);
    expect(find.text('總覽'), findsOneWidget);
    expect(find.text('交易'), findsOneWidget);
    expect(find.text('分析'), findsOneWidget);
    expect(find.text('設定'), findsOneWidget);
  });
}
