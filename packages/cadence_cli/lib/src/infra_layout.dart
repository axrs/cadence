part of 'infra_command.dart';

/// Gives the EventBridge Scheduler expressions of a [schedule] of the infra runner, or `null` if the scheduler cannot
/// express it.
///
/// - A cron expression `m h dom mon dow` becomes `cron(m h dom mon dow *)`. A macro such as `@daily` becomes its five
///   fields first. One of the two days must be `?`. If both
///   days have a value, the result is `null`. The days of the week become the names `SUN` to `SAT`.
/// - An interval of whole minutes becomes `rate(n minutes)`.
/// - Each time of an `at` schedule becomes one `cron` expression.
List<String>? schedulerExpressions(Map<String, Object?> schedule) {
  switch (schedule) {
    case {'cron': final String cron}:
      return _cronExpression(cron);
    case {'every': final int seconds}:
      if (seconds < Duration.secondsPerMinute || seconds % Duration.secondsPerMinute != 0) return null;
      final minutes = seconds ~/ Duration.secondsPerMinute;
      return ['rate($minutes ${minutes == 1 ? 'minute' : 'minutes'})'];
    case {'at': final List<Object?> times}:
      return [
        for (final time in times.whereType<String>())
          'cron(${int.parse(time.substring(3))} ${int.parse(time.substring(0, 2))} * * ? *)',
      ];
    default:
      return null;
  }
}

/// The macros of a cron expression, as `Schedule.cron` reads them.
const _cronMacros = {
  '@yearly': '0 0 1 1 *',
  '@annually': '0 0 1 1 *',
  '@monthly': '0 0 1 * *',
  '@weekly': '0 0 * * 0',
  '@daily': '0 0 * * *',
  '@midnight': '0 0 * * *',
  '@hourly': '0 * * * *',
};

/// Gives the expression of EventBridge Scheduler for the [cron] expression, or `null` if it cannot express it.
List<String>? _cronExpression(String cron) {
  final text = _cronMacros[cron.trim().toLowerCase()] ?? cron.trim();
  final fields = text.split(RegExp(r'\s+'));
  if (fields.length != 5) return null;
  var [minute, hour, day, month, weekday] = fields;
  if (weekday == '*') {
    weekday = '?';
  } else if (day == '*') {
    day = '?';
  } else {
    return null;
  }
  return ['cron($minute $hour $day $month ${_weekdays(weekday)} *)'];
}

const _days = ['SUN', 'MON', 'TUE', 'WED', 'THU', 'FRI', 'SAT', 'SUN'];

/// Gives the [field] of the days of the week with names, because EventBridge counts the days from 1 and cron from 0.
String _weekdays(String field) =>
    // The pattern gives a digit from 0 to 7, and the list has eight names.
    // ignore: avoid-unsafe-collection-methods
    field.replaceAllMapped(RegExp(r'(?<![/\d])([0-7])(?!\d)'), (match) => _days[int.parse(match[1]!)]);

/// Gives the endpoints of each function of the [declared] layout, and adds each problem to [problems].
///
/// If [declared] is empty, the function `app` has each of the [endpoints]. A problem is an endpoint name that is
/// not a route, an endpoint in two functions, or a route in no function.
Map<String, Set<String>> layout(Map<String, List<String>> declared, List<String> endpoints, List<String> problems) {
  if (declared.isEmpty) return {'app': endpoints.toSet()};
  final plan = _Layout(endpoints.toSet(), problems);
  for (final MapEntry(:key, :value) in declared.entries) {
    plan.declare(key, value);
  }
  final rest = [
    for (final MapEntry(:key, :value) in declared.entries)
      if (value case ['*']) key,
  ].lastOrNull;
  plan.placeRest(endpoints, rest);
  return plan.functions;
}

/// The endpoints of each function of a layout, while [layout] makes it.
final class _Layout {
  _Layout(this.known, this.problems);

  /// The endpoints of the app.
  final Set<String> known;

  /// The problems of the layout.
  final List<String> problems;

  /// The function of each endpoint that a function names.
  final owner = <String, String>{};

  /// The endpoints of each function.
  final functions = <String, Set<String>>{};

  /// Adds the function [name] with the endpoints that it [names]. The name `*` gives the function no endpoint here.
  void declare(String name, List<String> names) {
    final endpoints = functions[name] = {};
    if (names case ['*']) return;
    for (final endpoint in names) {
      if (!known.contains(endpoint)) {
        problems.add('the function $name names $endpoint, which is not an endpoint of the app');
      } else if (owner[endpoint] case final other?) {
        problems.add('the endpoint $endpoint is in the functions $other and $name');
      } else {
        owner[endpoint] = name;
        endpoints.add(endpoint);
      }
    }
  }

  /// Adds each of the [endpoints] that no function names to the function [rest]. If [rest] is `null`, adds a problem.
  void placeRest(List<String> endpoints, String? rest) {
    for (final name in endpoints.where((name) => !owner.containsKey(name))) {
      if (rest == null) {
        problems.add("the endpoint $name is in no function. Add it to a function, or give a function '*'");
      } else {
        functions[rest]!.add(name);
      }
    }
  }
}
