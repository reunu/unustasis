import 'package:flutter/widgets.dart';
import 'package:flutter_i18n/flutter_i18n.dart';

/// Translation shorthand for the recap screens.
String rt(BuildContext context, String key, [Map<String, String>? params]) =>
    FlutterI18n.translate(context, key, translationParams: params);

/// English and pirate share the English number and hour format.
bool _english(BuildContext context) =>
    const {'en', 'pi'}.contains(FlutterI18n.currentLocale(context)?.languageCode ?? 'en');

/// Whole numbers with a thousands separator, decimals with the local mark.
String recapNumber(BuildContext context, num value, {int decimals = 0}) {
  final english = _english(context);
  final fixed = value.toStringAsFixed(decimals);
  final parts = fixed.split('.');
  final digits = parts.first.replaceFirst('-', '');
  final buffer = StringBuffer(value < 0 ? '-' : '');
  for (var i = 0; i < digits.length; i++) {
    if (i > 0 && (digits.length - i) % 3 == 0) buffer.write(english ? ',' : '.');
    buffer.write(digits[i]);
  }
  if (parts.length > 1) buffer.write('${english ? '.' : ','}${parts[1]}');
  return buffer.toString();
}

String recapPercent(BuildContext context, double share) => recapNumber(context, (share * 100).round());

/// "5 PM" in English, "17:00" elsewhere.
String recapHour(BuildContext context, int hour) {
  if (!_english(context)) return '${hour.toString().padLeft(2, '0')}:00';
  final h = hour % 12 == 0 ? 12 : hour % 12;
  return '$h ${hour < 12 ? 'AM' : 'PM'}';
}

String recapMonth(BuildContext context, int month) => rt(context, 'recap_month_$month');

/// Upper-cases the first letter, for French and Dutch names shown on their own.
String recapCapitalized(String s) => s.isEmpty ? s : s[0].toUpperCase() + s.substring(1);

String recapWeekday(BuildContext context, int weekday) => rt(context, 'recap_weekday_$weekday');

String recapShortDate(BuildContext context, DateTime date) =>
    rt(context, 'recap_date_short', {'month': recapMonth(context, date.month), 'day': '${date.day}'});

String recapLongDate(BuildContext context, DateTime date) => rt(context, 'recap_date_long', {
      'weekday': recapWeekday(context, date.weekday),
      'month': recapMonth(context, date.month),
      'day': '${date.day}',
    });

String recapDistance(BuildContext context, double meters) => meters < 1000
    ? '${recapNumber(context, meters.round())} m'
    : '${recapNumber(context, meters / 1000, decimals: meters < 100000 ? 1 : 0)} km';
