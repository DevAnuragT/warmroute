import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:warmroute/app/theme.dart';
import 'package:warmroute/app/visualizations.dart';

void main() {
  for (final dark in [false, true]) {
    testWidgets(
      'Cargo summary checks allocations at narrow width, dark=$dark',
      (tester) async {
        tester.view.physicalSize = const Size(320, 860);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        Future<void> render(int qty) async {
          await tester.pumpWidget(
            MaterialApp(
              theme: dark ? warmDarkTheme() : warmTheme(),
              home: Scaffold(
                body: MediaQuery(
                  data: MediaQueryData(
                    textScaler: TextScaler.linear(1.6),
                    disableAnimations: true,
                  ),
                  child: SingleChildScrollView(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        const CustodyBar(
                          batch: {
                            'donatedQty': 50,
                            'available': 10,
                            'reserved': 0,
                            'inTransit': 40,
                            'delivered': 0,
                          },
                        ),
                        Redistribution(
                          mission: {
                            'status': 'IN_TRANSIT',
                            'itemType': 'BLANKET',
                            'initialQty': 40,
                            'remainingCargo': 40,
                            'planVersion': 2,
                            'planChange': {'previousVersion': 1},
                            'stops': [
                              {'shelterId': 'AIIMS', 'remainingQty': 10},
                              {'shelterId': 'Safdarjung', 'remainingQty': qty},
                            ],
                          },
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
        }

        await render(30);
        expect(find.text('Cargo accounted for · 40'), findsOneWidget);
        expect(find.text('30'), findsOneWidget);
        await render(29);
        expect(find.text('Cargo totals differ'), findsOneWidget);
        expect(find.text('Cargo accounted for · 40'), findsNothing);
      },
    );
  }
}
