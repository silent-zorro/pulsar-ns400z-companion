import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import 'package:pulsar_ns400z_companion/core/app_state.dart';
import 'package:pulsar_ns400z_companion/core/ride/ride_history.dart';
import 'package:pulsar_ns400z_companion/core/storage/maintenance_store.dart';
import 'package:pulsar_ns400z_companion/features/maintenance/maintenance_screen.dart';
import 'package:pulsar_ns400z_companion/main.dart';

Widget _app(BikeAppState s) =>
    ChangeNotifierProvider.value(value: s, child: const PulsarCompanionApp());

void main() {
  testWidgets('every screen fits a small phone with large text', (tester) async {
    final s = BikeAppState(autoInit: false)
      ..loaded = true
      ..settings.onboarded = true
      ..maintenanceItems = MaintenanceStore.defaults();
    await tester.binding.setSurfaceSize(const Size(360, 740));
    tester.platformDispatcher.textScaleFactorTestValue = 1.3;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await tester.pumpWidget(_app(s));
    await tester.pumpAndSettle();
    for (final tab in ['Ride', 'Bike', 'Service', 'More']) {
      await tester.tap(find.widgetWithText(NavigationDestination, tab));
      await tester.pumpAndSettle();
      // Scroll to the bottom so every row gets laid out.
      await tester.fling(find.byType(Scrollable).last, const Offset(0, -3000), 3000);
      await tester.pumpAndSettle();
    }
    expect(tester.takeException(), isNull);
  });

  testWidgets('odometer warning shows and fits when the odometer is behind', (tester) async {
    final items = MaintenanceStore.defaults();
    items[0] = items[0].copyWith(lastServiceOdometerKm: 1287);
    final s = BikeAppState(autoInit: false)
      ..loaded = true
      ..settings.onboarded = true
      ..maintenanceItems = items;
    await tester.binding.setSurfaceSize(const Size(360, 740));
    tester.platformDispatcher.textScaleFactorTestValue = 1.3;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await tester.pumpWidget(_app(s));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(NavigationDestination, 'Service'));
    await tester.pumpAndSettle();
    expect(find.text('Check your odometer'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('ride history, ride detail and fuel dialog fit a small phone', (tester) async {
    final s = BikeAppState(autoInit: false)
      ..loaded = true
      ..settings.onboarded = true
      ..maintenanceItems = MaintenanceStore.defaults();
    s.history.rides.add(RideRecord(
      id: 'r1',
      start: DateTime(2026, 10, 18, 20, 47),
      end: DateTime(2026, 10, 18, 22, 3),
      distanceKm: 30.8,
      movingSeconds: 3747,
      maxKmh: 91.5,
      maxLeanLeft: 28,
      maxLeanRight: 33,
      best0to60: 3.4,
      points: [for (var i = 0; i < 50; i++) [13.0 + i * 0.001, 77.6 + (i % 7) * 0.001]],
    ));
    await tester.binding.setSurfaceSize(const Size(360, 740));
    tester.platformDispatcher.textScaleFactorTestValue = 1.3;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await tester.pumpWidget(_app(s));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(find.text('Ride history'), 300, scrollable: find.byType(Scrollable).first);
    await tester.tap(find.text('Ride history'));
    await tester.pumpAndSettle();
    expect(find.textContaining('1 rides'), findsOneWidget);
    await tester.tap(find.textContaining('30.8 km'));
    await tester.pumpAndSettle();
    expect(find.text('Open route in Google Maps'), findsOneWidget);
    await tester.fling(find.byType(Scrollable).last, const Offset(0, -2000), 3000);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await tester.pageBack();
    await tester.pumpAndSettle();
    await tester.pageBack();
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(NavigationDestination, 'Service'));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(find.text('Log a fill-up'), 300, scrollable: find.descendant(of: find.byType(MaintenanceScreen), matching: find.byType(Scrollable)).first);
    await tester.drag(
        find.descendant(of: find.byType(MaintenanceScreen), matching: find.byType(Scrollable)).first,
        const Offset(0, -250));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Log a fill-up'));
    await tester.pumpAndSettle();
    expect(find.text('Filled to full'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('onboarding fits a small phone', (tester) async {
    final s = BikeAppState(autoInit: false)..loaded = true;
    await tester.binding.setSurfaceSize(const Size(360, 640));
    await tester.pumpWidget(_app(s));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Get started'));
    await tester.pumpAndSettle();
    expect(find.text('A few permissions'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('first launch shows the welcome tour', (tester) async {
    final s = BikeAppState(autoInit: false)..loaded = true;
    await tester.pumpWidget(_app(s));
    await tester.pumpAndSettle();
    expect(find.textContaining('connected.'), findsOneWidget);
    expect(find.text('Get started'), findsOneWidget);
  });

  testWidgets('home has four tabs and a connect button', (tester) async {
    final s = BikeAppState(autoInit: false)
      ..loaded = true
      ..settings.onboarded = true
      ..maintenanceItems = MaintenanceStore.defaults();
    await tester.binding.setSurfaceSize(const Size(412, 915));
    await tester.pumpWidget(_app(s));
    await tester.pumpAndSettle();

    expect(find.text('Find my bike'), findsOneWidget);
    for (final tab in ['Ride', 'Bike', 'Service', 'More']) {
      expect(find.widgetWithText(NavigationDestination, tab), findsOneWidget);
    }
    expect(find.text('km/h'), findsOneWidget);

    await tester.tap(find.widgetWithText(NavigationDestination, 'Bike'));
    await tester.pumpAndSettle();
    expect(find.text('Caller ID'), findsOneWidget);

    await tester.tap(find.widgetWithText(NavigationDestination, 'Service'));
    await tester.pumpAndSettle();
    expect(find.text('Next up'), findsOneWidget);
  });
}
