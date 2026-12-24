import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile/core/widgets/sticky_pill_button.dart';

void main() {
  testWidgets('StickyPillButton expands normally and compacts with keyboard', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: MediaQuery(
            data: MediaQueryData(viewInsets: EdgeInsets.zero),
            child: StickyPillButton(
              label: 'Daftar Akun',
              helperText: 'Semua data aman',
              compactIcon: Icons.arrow_forward_rounded,
              onPressed: null,
            ),
          ),
        ),
      ),
    );

    expect(find.text('Daftar Akun'), findsOneWidget);
    expect(find.text('Semua data aman'), findsOneWidget);
    expect(find.byIcon(Icons.arrow_forward_rounded), findsNothing);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: MediaQuery(
            data: const MediaQueryData(viewInsets: EdgeInsets.only(bottom: 280)),
            child: StickyPillButton(
              label: 'Daftar Akun',
              helperText: 'Semua data aman',
              compactIcon: Icons.arrow_forward_rounded,
              onPressed: () {},
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Semua data aman'), findsNothing);
    expect(find.byIcon(Icons.arrow_forward_rounded), findsOneWidget);
  });
}
