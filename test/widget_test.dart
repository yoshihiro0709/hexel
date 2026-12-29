import 'package:flutter_test/flutter_test.dart';
import 'package:hexel/main.dart';

void main() {
  testWidgets('HexelApp renders welcome screen and loads sample files', (tester) async {
    await tester.pumpWidget(const HexelApp());

    expect(find.text('Hexel'), findsWidgets);
    expect(find.text('サンプルで試す（2ファイル）'), findsOneWidget);

    await tester.tap(find.text('サンプルで試す（2ファイル）'));
    await tester.pumpAndSettle();

    expect(find.text('sample_v1.bin'), findsOneWidget);
    expect(find.text('sample_v2.bin'), findsOneWidget);
  });
}
