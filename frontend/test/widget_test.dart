import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:frontend/main.dart'; // Ensure this matches your package name in pubspec.yaml

void main() {
  testWidgets('App smoke test', (WidgetTester tester) async {
    // Build our app and trigger a frame.
    await tester.pumpWidget(const MaterialApp(home: RfpEditorScreen()));

    // Verify that our title exists
    expect(find.text('Rfp Editor Workbench'), findsOneWidget);
  });
}
