import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:purchase_ledger/core/settings/currency_codes_dialog.dart';
import 'package:purchase_ledger/core/settings/currency_settings.dart';

void main() {
  test('currency normalization rejects duplicates even across case and spaces', () {
    expect(CurrencySettings.validateCodes('yer, SAR, usd'),
        ['YER', 'SAR', 'USD']);
    expect(() => CurrencySettings.validateCodes('YER, yer'),
        throwsFormatException);
    expect(() => CurrencySettings.validateCodes('YER, '),
        throwsFormatException);
    expect(() => CurrencySettings.validateCodes('RY'),
        throwsFormatException);
  });

  testWidgets('currency editor saves, closes, reopens and owns its controller',
      (tester) async {
    final saved = <List<String>>[];
    await tester.pumpWidget(MaterialApp(
      locale: const Locale('en'),
      supportedLocales: const [Locale('en'), Locale('ar')],
      localizationsDelegates: const [
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      home: Scaffold(body: Builder(builder: (context) => TextButton(
        onPressed: () => showDialog<bool>(
          context: context,
          builder: (_) => CurrencyCodesDialog(
            initialCodes: const {'YER', 'SAR'},
            onSave: (codes) async => saved.add(codes),
          ),
        ),
        child: const Text('Open currency settings'),
      ))),
    ));

    for (var attempt = 0; attempt < 3; attempt++) {
      await tester.tap(find.text('Open currency settings'));
      await tester.pumpAndSettle();
      expect(find.byType(CurrencyCodesDialog), findsOneWidget);
      await tester.enterText(find.byType(TextField), 'yer, YER');
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      expect(find.text('Use unique three-letter currency codes separated by commas.'), findsOneWidget);
      await tester.enterText(find.byType(TextField), 'YER, sar, usd');
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      expect(find.byType(CurrencyCodesDialog), findsNothing);
      expect(tester.takeException(), isNull);
    }
    expect(saved, [
      ['YER', 'SAR', 'USD'],
      ['YER', 'SAR', 'USD'],
      ['YER', 'SAR', 'USD'],
    ]);
  });

  testWidgets('currency dialog cancel does not save or throw during pop',
      (tester) async {
    var saves = 0;
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(body: Builder(builder: (context) => TextButton(
        onPressed: () => showDialog<bool>(
          context: context,
          builder: (_) => CurrencyCodesDialog(
            initialCodes: const {'USD'},
            onSave: (_) async { saves++; },
          ),
        ),
        child: const Text('Open'),
      ))),
    ));
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'USD, SAR');
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(saves, 0);
    expect(tester.takeException(), isNull);
  });

  testWidgets('modal survives changes to app theme and locale',
      (tester) async {
    late StateSetter rebuildRoot;
    var arabic = false;
    var dark = false;
    await tester.pumpWidget(StatefulBuilder(builder: (context, update) {
      rebuildRoot = update;
      return MaterialApp(
        locale: Locale(arabic ? 'ar' : 'en'),
        supportedLocales: const [Locale('en'), Locale('ar')],
        localizationsDelegates: const [
          GlobalMaterialLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
        ],
        theme: ThemeData.light(),
        darkTheme: ThemeData.dark(),
        themeMode: dark ? ThemeMode.dark : ThemeMode.light,
        themeAnimationDuration: Duration.zero,
        home: Scaffold(body: Builder(builder: (dialogContext) =>
          TextButton(onPressed: () => showDialog<void>(
            context: dialogContext,
            builder: (_) => CurrencyCodesDialog(
              initialCodes: const {'YER'},
              onSave: (_) async {},
            ),
          ), child: const Text('Open')))),
      );
    }));
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    rebuildRoot(() { arabic = true; dark = true; });
    await tester.pumpAndSettle();
    expect(find.text('حفظ'), findsOneWidget);
    rebuildRoot(() { arabic = false; dark = false; });
    await tester.pumpAndSettle();
    expect(find.text('Save'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

}
