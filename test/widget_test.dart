import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import 'package:testev/main.dart';

void main() {
  testWidgets('launches to the connect screen', (tester) async {
    await tester.pumpWidget(
      ChangeNotifierProvider(
        create: (_) => AppModel(const {}), // no DBCs needed for this smoke test
        child: const TESTEVApp(),
      ),
    );
    await tester.pump();

    // Connect screen shows the TESTEV wordmark and a WiFi connect action.
    expect(find.text('TESTEV'), findsWidgets);
    expect(find.text('Connect via WiFi'), findsOneWidget);
  });
}
