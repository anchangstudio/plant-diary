import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:plant_diary/main.dart';

void main() {
  // 初始化 SharedPreferences 的 Mock 預設值，保證測試環境正常
  SharedPreferences.setMockInitialValues({});

  testWidgets('植人日記首頁顯示測試 - 初始狀態為空', (WidgetTester tester) async {
    // 建立 App 並觸發第一幀
    await tester.pumpWidget(const PlantDiaryApp());
    await tester.pump(const Duration(milliseconds: 500));

    // 點擊開始我的植人日記按鈕
    await tester.tap(find.text('點擊開始我的植人日記'));
    await tester.pump(const Duration(milliseconds: 500));

    // 點擊訪客登入按鈕
    await tester.tap(find.text('訪客登入'));
    await tester.pump(const Duration(milliseconds: 500));
    
    // 讓非同步資料與導航過渡完成
    await tester.pump(const Duration(milliseconds: 500));

    // 驗證首頁標題「我的植物 🌱」有正確顯示
    expect(find.text('我的植物 🌱'), findsOneWidget);

    // 驗證無植物時的提示文字「還沒有任何植物」有顯示
    expect(find.text('還沒有任何植物'), findsOneWidget);
  });
}
