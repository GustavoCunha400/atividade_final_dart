import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:yaansi/yaansi.dart';

const sensorDirectoryPath = r'C:\CLIMA\SENSORES';

String redText(String message) => red(message);
String yellowText(String message) => yellow(message);
String blueText(String message) => blue(message);
String greenText(String message) => green(message);

Future<void> main() async {
  await runApp();
}

Future<void> runApp() async {
  print('Olá, Marcelo. Que relatório você precisa?');
  print('1 - TEMPERATURA');
  print('2 - UMIDADE');
  print('3 - DIREÇÃO DO VENTO');
  stdout.write('DIGITE O NÚMERO DA OPÇÃO DESEJADA: ');
  final option = stdin.readLineSync()?.trim();

  if (option == null || option.isEmpty) {
    printError('Nenhuma opção escolhida.');
    return;
  }

  try {
    final records = await loadAllSensorData();
    if (records.isEmpty) {
      printError('FALHA AO EXTRAIR INFORMAÇÕES, NENHUM ARQUIVO ENCONTRADO.');
      return;
    }

    switch (option) {
      case '1':
        await generateTemperatureReport(records);
        break;
      case '2':
        await generateHumidityReport(records);
        break;
      case '3':
        await generateWindReport(records);
        break;
      default:
        printError('Opção inválida. Escolha 1, 2 ou 3.');
    }
  } on FileSystemException catch (e) {
    printError('FALHA NA LEITURA DE UM ARQUIVO: ${e.message}');
  } catch (e) {
    printError('FALHA NA LEITURA DE UM ARQUIVO: ${e.toString()}');
  }
}

Future<List<SensorRecord>> loadAllSensorData() async {
  final directory = Directory(sensorDirectoryPath);
  if (!await directory.exists()) {
    throw FileSystemException('Diretório não encontrado', sensorDirectoryPath);
  }

  final records = <SensorRecord>[];
  await for (final entity in directory.list(recursive: false)) {
    if (entity is File && entity.path.toLowerCase().endsWith('.csv')) {
      final fileRecords = await parseCsvFile(entity);
      records.addAll(fileRecords);
    }
  }
  return records;
}

Future<List<SensorRecord>> parseCsvFile(File file) async {
  final filename = file.path.split(Platform.pathSeparator).last;
  final nameWithoutExtension = filename.replaceAll('.csv', '').replaceAll('.CSV', '');
  final parts = nameWithoutExtension.split('_');
  if (parts.length < 3) {
    throw FormatException('Nome de arquivo inválido: $filename');
  }

  final state = parts[0].toUpperCase();
  final year = int.tryParse(parts[1]) ??
      (throw FormatException('Ano inválido no nome do arquivo: $filename'));
  final month = int.tryParse(parts[2]) ??
      (throw FormatException('Mês inválido no nome do arquivo: $filename'));

  final rawLines = await file.readAsLines(encoding: utf8);
  if (rawLines.isEmpty) {
    return [];
  }

  final header = rawLines.first;
  final headerColumns = splitCsvLine(header);

  final headerInfo = <String, int>{};
  final headerUnits = <String, String>{};
  for (var index = 0; index < headerColumns.length; index++) {
    final normalized = normalizeText(headerColumns[index]);
    if (normalized.contains('data') || normalized.contains('date')) {
      headerInfo['date'] = index;
    }
    if (normalized.contains('hora') || normalized.contains('time')) {
      headerInfo['time'] = index;
    }
    if (normalized.contains('temperatura') || normalized.contains('temp')) {
      headerInfo['temperature'] = index;
      headerUnits['temperature'] = findUnit(headerColumns[index]);
    }
    if (normalized.contains('umidade') || normalized.contains('humidity')) {
      headerInfo['humidity'] = index;
    }
    if (normalized.contains('velocidade') || normalized.contains('wind speed')) {
      headerInfo['windSpeed'] = index;
      headerUnits['windSpeed'] = findUnit(headerColumns[index]);
    }
    if (normalized.contains('direcao') || normalized.contains('direção') || normalized.contains('wind direction')) {
      headerInfo['windDirection'] = index;
      headerUnits['windDirection'] = findUnit(headerColumns[index]);
    }
  }

  if (!headerInfo.containsKey('temperature') || !headerInfo.containsKey('humidity') ||
      !headerInfo.containsKey('windSpeed') || !headerInfo.containsKey('windDirection')) {
    throw FormatException('Cabecalho CSV incompleto em $filename');
  }

  final records = <SensorRecord>[];
  for (var lineIndex = 1; lineIndex < rawLines.length; lineIndex++) {
    final row = rawLines[lineIndex].trim();
    if (row.isEmpty) {
      continue;
    }

    final cells = splitCsvLine(row);
    if (cells.length <= headerInfo.values.reduce(max)) {
      continue;
    }

    final temperatureText = cells[headerInfo['temperature']!].trim();
    final humidityText = cells[headerInfo['humidity']!].trim();
    final windSpeedText = cells[headerInfo['windSpeed']!].trim();
    final windDirectionText = cells[headerInfo['windDirection']!].trim();

    final temperature = parseTemperature(temperatureText, headerUnits['temperature']);
    final humidity = parseDouble(humidityText);
    final windSpeed = parseWindSpeed(windSpeedText, headerUnits['windSpeed']);
    final direction = parseWindDirection(windDirectionText, headerUnits['windDirection']);

    if (temperature == null || humidity == null || windSpeed == null || direction == null) {
      continue;
    }

    final hour = extractHourFromRow(cells, headerInfo);

    records.add(SensorRecord(
      state: state,
      year: year,
      month: month,
      hour: hour,
      temperatureC: temperature,
      humidity: humidity,
      windSpeedMs: windSpeed,
      windDirectionDegrees: direction,
    ));
  }

  return records;
}

List<String> splitCsvLine(String line) {
  final parts = <String>[];
  final separator = line.contains(';') ? ';' : ',';
  final raw = line.split(separator);
  for (var part in raw) {
    parts.add(part.trim());
  }
  return parts;
}

String normalizeText(String text) {
  var normalized = text.toLowerCase();
  normalized = normalized.replaceAll(RegExp(r'[ãáàâä]'), 'a');
  normalized = normalized.replaceAll(RegExp(r'[éèêë]'), 'e');
  normalized = normalized.replaceAll(RegExp(r'[íìîï]'), 'i');
  normalized = normalized.replaceAll(RegExp(r'[óòôõö]'), 'o');
  normalized = normalized.replaceAll(RegExp(r'[úùûü]'), 'u');
  normalized = normalized.replaceAll(RegExp(r'[ç]'), 'c');
  normalized = normalized.replaceAll(RegExp(r'[^a-z0-9%()/ ]'), '');
  return normalized;
}

String findUnit(String headerColumn) {
  final match = RegExp(r'\(([^)]+)\)').firstMatch(headerColumn);
  return match?.group(1)?.toLowerCase() ?? '';
}

double? parseDouble(String text) {
  final normalized = text.replaceAll(',', '.').replaceAll(RegExp(r'[^0-9+\-\.eE]'), '');
  return double.tryParse(normalized);
}

double? parseTemperature(String text, String? unit) {
  final value = parseDouble(text);
  if (value == null) {
    return null;
  }
  final normalizedUnit = (unit ?? '').toLowerCase();
  if (normalizedUnit.contains('f')) {
    return (value - 32) * 5 / 9;
  }
  if (normalizedUnit.contains('k')) {
    return value - 273.15;
  }
  return value;
}

double? parseWindSpeed(String text, String? unit) {
  final value = parseDouble(text);
  if (value == null) {
    return null;
  }
  final normalizedUnit = (unit ?? '').toLowerCase();
  if (normalizedUnit.contains('km')) {
    return value / 3.6;
  }
  if (normalizedUnit.contains('mph')) {
    return value / 2.23694;
  }
  return value;
}

double? parseWindDirection(String text, String? unit) {
  final value = parseDouble(text);
  if (value == null) {
    return null;
  }
  final normalizedUnit = (unit ?? '').toLowerCase();
  if (normalizedUnit.contains('rad')) {
    return value * 180 / pi;
  }
  return value;
}

int? extractHourFromRow(List<String> cells, Map<String, int> headerInfo) {
  if (headerInfo.containsKey('time')) {
    final hourText = cells[headerInfo['time']!].trim();
    final parsed = parseHour(hourText);
    if (parsed != null) {
      return parsed;
    }
  }

  if (headerInfo.containsKey('date')) {
    final dateText = cells[headerInfo['date']!].trim();
    final parsed = parseHour(dateText);
    if (parsed != null) {
      return parsed;
    }

    final dateTime = tryParseDate(dateText);
    if (dateTime != null) {
      return dateTime.hour;
    }
  }

  final combinedText = cells.join(' ');
  final parsed = parseHour(combinedText);
  if (parsed != null) {
    return parsed;
  }

  return null;
}

DateTime? tryParseDate(String value) {
  try {
    return DateTime.parse(value);
  } catch (_) {
    final cleaned = value.replaceAll('/', '-');
    try {
      return DateTime.parse(cleaned);
    } catch (_) {
      return null;
    }
  }
}

int? parseHour(String text) {
  final match = RegExp(r'([01]?\d|2[0-3])[:h]([0-5]\d)?').firstMatch(text);
  if (match != null) {
    return int.tryParse(match.group(1)!);
  }
  final digits = RegExp(r'\d{1,2}').firstMatch(text);
  if (digits != null) {
    final hour = int.tryParse(digits.group(0)!);
    if (hour != null && hour >= 0 && hour < 24) {
      return hour;
    }
  }
  return null;
}

class SensorRecord {
  final String state;
  final int year;
  final int month;
  final int? hour;
  final double temperatureC;
  final double humidity;
  final double windSpeedMs;
  final double windDirectionDegrees;

  SensorRecord({
    required this.state,
    required this.year,
    required this.month,
    required this.hour,
    required this.temperatureC,
    required this.humidity,
    required this.windSpeedMs,
    required this.windDirectionDegrees,
  });
}

Future<void> generateTemperatureReport(List<SensorRecord> records) async {
  final report = StringBuffer();
  report.writeln('RELATÓRIO DE TEMPERATURA');
  report.writeln('Diretório de leitura: $sensorDirectoryPath');
  report.writeln('');

  final states = groupByState(records);
  for (final state in states.keys.toList()..sort()) {
    report.writeln('ESTADO: $state');
    print('ESTADO: $state');

    final recordsByYear = groupByYear(states[state]!);
    for (final year in recordsByYear.keys.toList()..sort()) {
      final yearRecords = recordsByYear[year]!;
      final avg = average(yearRecords.map((r) => r.temperatureC).toList());
      final maxValue = yearRecords.map((r) => r.temperatureC).reduce(max);
      final minValue = yearRecords.map((r) => r.temperatureC).reduce(min);
      report.writeln('Ano $year');
      report.writeln('  Média anual: ${formatTemperatureLine(avg)}');
      report.writeln('  Máxima anual: ${formatTemperatureLine(maxValue)}');
      report.writeln('  Mínima anual: ${formatTemperatureLine(minValue)}');
      print('Ano $year');
      print('  Média anual: ${coloredTemperatureLine(avg)}');
      print('  Máxima anual: ${coloredTemperatureLine(maxValue)}');
      print('  Mínima anual: ${coloredTemperatureLine(minValue)}');

      final recordsByMonth = groupByMonth(yearRecords);
      for (final month in recordsByMonth.keys.toList()..sort()) {
        final monthRecords = recordsByMonth[month]!;
        final monthAvg = average(monthRecords.map((r) => r.temperatureC).toList());
        final monthMax = monthRecords.map((r) => r.temperatureC).reduce(max);
        final monthMin = monthRecords.map((r) => r.temperatureC).reduce(min);
        report.writeln('  Mês $month');
        report.writeln('    Média: ${formatTemperatureLine(monthAvg)}');
        report.writeln('    Máxima: ${formatTemperatureLine(monthMax)}');
        report.writeln('    Mínima: ${formatTemperatureLine(monthMin)}');
        print('  Mês $month');
        print('    Média: ${coloredTemperatureLine(monthAvg)}');
        print('    Máxima: ${coloredTemperatureLine(monthMax)}');
        print('    Mínima: ${coloredTemperatureLine(monthMin)}');
      }
    }

    final hourlyAverages = groupByHour(states[state]!);
    if (hourlyAverages.isNotEmpty) {
      report.writeln('Média por horário:');
      print('Média por horário:');
      for (final hour in hourlyAverages.keys.toList()..sort()) {
        final hourAvg = average(hourlyAverages[hour]!.map((r) => r.temperatureC).toList());
        report.writeln('  Hora ${hour.toString().padLeft(2, '0')}: ${formatTemperatureLine(hourAvg)}');
        print('  Hora ${hour.toString().padLeft(2, '0')}: ${coloredTemperatureLine(hourAvg)}');
      }
    } else {
      report.writeln('Média por horário: informação não disponível.');
      print('Média por horário: informação não disponível.');
    }
    report.writeln('');
    print('');
  }

  await askToSaveReport('CLIMA', report.toString());
}

Future<void> generateHumidityReport(List<SensorRecord> records) async {
  final report = StringBuffer();
  report.writeln('RELATÓRIO DE UMIDADE');
  report.writeln('Diretório de leitura: $sensorDirectoryPath');
  report.writeln('');

  final states = groupByState(records);
  for (final state in states.keys.toList()..sort()) {
    report.writeln('ESTADO: $state');
    print('ESTADO: $state');

    final recordsByYear = groupByYear(states[state]!);
    for (final year in recordsByYear.keys.toList()..sort()) {
      final yearRecords = recordsByYear[year]!;
      final avg = average(yearRecords.map((r) => r.humidity).toList());
      final maxValue = yearRecords.map((r) => r.humidity).reduce(max);
      final minValue = yearRecords.map((r) => r.humidity).reduce(min);
      report.writeln('Ano $year');
      report.writeln('  Média anual: ${formatHumidityLine(avg)}');
      report.writeln('  Máxima anual: ${formatHumidityLine(maxValue, type: _HumidityType.max)}');
      report.writeln('  Mínima anual: ${formatHumidityLine(minValue, type: _HumidityType.min)}');
      print('Ano $year');
      print('  Média anual: ${coloredHumidityLine(avg)}');
      print('  Máxima anual: ${coloredHumidityLine(maxValue, type: _HumidityType.max)}');
      print('  Mínima anual: ${coloredHumidityLine(minValue, type: _HumidityType.min)}');

      final recordsByMonth = groupByMonth(yearRecords);
      for (final month in recordsByMonth.keys.toList()..sort()) {
        final monthRecords = recordsByMonth[month]!;
        final monthAvg = average(monthRecords.map((r) => r.humidity).toList());
        final monthMax = monthRecords.map((r) => r.humidity).reduce(max);
        final monthMin = monthRecords.map((r) => r.humidity).reduce(min);
        report.writeln('  Mês $month');
        report.writeln('    Média: ${formatHumidityLine(monthAvg)}');
        report.writeln('    Máxima: ${formatHumidityLine(monthMax, type: _HumidityType.max)}');
        report.writeln('    Mínima: ${formatHumidityLine(monthMin, type: _HumidityType.min)}');
        print('  Mês $month');
        print('    Média: ${coloredHumidityLine(monthAvg)}');
        print('    Máxima: ${coloredHumidityLine(monthMax, type: _HumidityType.max)}');
        print('    Mínima: ${coloredHumidityLine(monthMin, type: _HumidityType.min)}');
      }
    }
    report.writeln('');
    print('');
  }

  await askToSaveReport('UMIDADE', report.toString());
}

Future<void> generateWindReport(List<SensorRecord> records) async {
  final report = StringBuffer();
  report.writeln('RELATÓRIO DE VELOCIDADE E DIREÇÃO DO VENTO');
  report.writeln('Diretório de leitura: $sensorDirectoryPath');
  report.writeln('');

  final states = groupByState(records);
  for (final state in states.keys.toList()..sort()) {
    report.writeln('ESTADO: $state');
    print('ESTADO: $state');

    final recordsByYear = groupByYear(states[state]!);
    for (final year in recordsByYear.keys.toList()..sort()) {
      final yearRecords = recordsByYear[year]!;
      final avgSpeed = average(yearRecords.map((r) => r.windSpeedMs).toList());
      final maxSpeed = yearRecords.map((r) => r.windSpeedMs).reduce(max);
      final minSpeed = yearRecords.map((r) => r.windSpeedMs).reduce(min);
      final mostFrequentYearDirection = mostFrequentDirection(yearRecords);

      report.writeln('Ano $year');
      report.writeln('  Velocidade média anual: ${formatWindSpeedLine(avgSpeed)}');
      report.writeln('  Velocidade máxima anual: ${formatWindSpeedLine(maxSpeed)}');
      report.writeln('  Velocidade mínima anual: ${formatWindSpeedLine(minSpeed)}');
      if (mostFrequentYearDirection != null) {
        report.writeln('  Direção mais frequente anual: ${formatDirectionLine(mostFrequentYearDirection)}');
      }
      print('Ano $year');
      print('  Velocidade média anual: ${formatWindSpeedLine(avgSpeed)}');
      print('  Velocidade máxima anual: ${formatWindSpeedLine(maxSpeed)}');
      print('  Velocidade mínima anual: ${formatWindSpeedLine(minSpeed)}');
      if (mostFrequentYearDirection != null) {
        print('  Direção mais frequente anual: ${yellowText(formatDirectionLine(mostFrequentYearDirection))}');
      }

      final recordsByMonth = groupByMonth(yearRecords);
      for (final month in recordsByMonth.keys.toList()..sort()) {
        final monthRecords = recordsByMonth[month]!;
        final monthAvgSpeed = average(monthRecords.map((r) => r.windSpeedMs).toList());
        final monthMaxSpeed = monthRecords.map((r) => r.windSpeedMs).reduce(max);
        final monthMinSpeed = monthRecords.map((r) => r.windSpeedMs).reduce(min);
        final mostFrequentMonthDirection = mostFrequentDirection(monthRecords);
        report.writeln('  Mês $month');
        report.writeln('    Velocidade média: ${formatWindSpeedLine(monthAvgSpeed)}');
        report.writeln('    Velocidade máxima: ${formatWindSpeedLine(monthMaxSpeed)}');
        report.writeln('    Velocidade mínima: ${formatWindSpeedLine(monthMinSpeed)}');
        if (mostFrequentMonthDirection != null) {
          report.writeln('    Direção mais frequente: ${formatDirectionLine(mostFrequentMonthDirection)}');
        }
        print('  Mês $month');
        print('    Velocidade média: ${formatWindSpeedLine(monthAvgSpeed)}');
        print('    Velocidade máxima: ${formatWindSpeedLine(monthMaxSpeed)}');
        print('    Velocidade mínima: ${formatWindSpeedLine(monthMinSpeed)}');
        if (mostFrequentMonthDirection != null) {
          print('    Direção mais frequente: ${yellowText(formatDirectionLine(mostFrequentMonthDirection))}');
        }
      }
    }
    report.writeln('');
    print('');
  }

  await askToSaveReport('VENTO', report.toString());
}

Map<String, List<SensorRecord>> groupByState(List<SensorRecord> records) {
  final grouped = <String, List<SensorRecord>>{};
  for (final record in records) {
    grouped.putIfAbsent(record.state, () => []).add(record);
  }
  return grouped;
}

Map<int, List<SensorRecord>> groupByYear(List<SensorRecord> records) {
  final grouped = <int, List<SensorRecord>>{};
  for (final record in records) {
    grouped.putIfAbsent(record.year, () => []).add(record);
  }
  return grouped;
}

Map<int, List<SensorRecord>> groupByHour(List<SensorRecord> records) {
  final grouped = <int, List<SensorRecord>>{};
  for (final record in records) {
    if (record.hour != null) {
      grouped.putIfAbsent(record.hour!, () => []).add(record);
    }
  }
  return grouped;
}

Map<int, List<SensorRecord>> groupByMonth(List<SensorRecord> records) {
  final grouped = <int, List<SensorRecord>>{};
  for (final record in records) {
    grouped.putIfAbsent(record.month, () => []).add(record);
  }
  return grouped;
}

String formatTemperatureLine(double value) {
  return '${value.toStringAsFixed(1)} °C / ${celsiusToFahrenheit(value).toStringAsFixed(1)} °F / ${celsiusToKelvin(value).toStringAsFixed(1)} K';
}

String coloredTemperatureLine(double value) {
  final celsius = redText('${value.toStringAsFixed(1)} °C');
  final fahrenheit = yellowText('${celsiusToFahrenheit(value).toStringAsFixed(1)} °F');
  final kelvin = blueText('${celsiusToKelvin(value).toStringAsFixed(1)} K');
  return '$celsius / $fahrenheit / $kelvin';
}

String formatHumidityLine(double value, {_HumidityType type = _HumidityType.average}) {
  return '${value.toStringAsFixed(1)} %';
}

String coloredHumidityLine(double value, {_HumidityType type = _HumidityType.average}) {
  final text = '${value.toStringAsFixed(1)} %';
  if (type == _HumidityType.average) {
    return greenText(text);
  }
  if (type == _HumidityType.max) {
    return redText(text);
  }
  return blueText(text);
}

String formatWindSpeedLine(double speedMs) {
  final kmh = speedMs * 3.6;
  final mph = speedMs * 2.23694;
  return '${speedMs.toStringAsFixed(1)} m/s | ${kmh.toStringAsFixed(1)} km/h | ${mph.toStringAsFixed(1)} mph';
}

String formatDirectionLine(double degrees) {
  final radians = degrees * pi / 180;
  return '${degrees.toStringAsFixed(1)}° / ${radians.toStringAsFixed(2)} rad';
}

double average(List<double> values) {
  if (values.isEmpty) {
    return 0.0;
  }
  return values.reduce((a, b) => a + b) / values.length;
}

double celsiusToFahrenheit(double celsius) => celsius * 9 / 5 + 32;
double celsiusToKelvin(double celsius) => celsius + 273.15;

double? mostFrequentDirection(List<SensorRecord> records) {
  if (records.isEmpty) {
    return null;
  }
  final counts = <int, int>{};
  for (final record in records) {
    final normalized = record.windDirectionDegrees.round();
    counts[normalized] = (counts[normalized] ?? 0) + 1;
  }
  final sorted = counts.entries.toList()
    ..sort((a, b) {
      final countDiff = b.value.compareTo(a.value);
      return countDiff != 0 ? countDiff : a.key.compareTo(b.key);
    });
  return sorted.first.key.toDouble();
}

Future<void> askToSaveReport(String prefix, String content) async {
  stdout.write('Deseja salvar este relatório em arquivo? (s/N): ');
  final answer = stdin.readLineSync()?.trim().toLowerCase();
  if (answer == 's' || answer == 'sim') {
    final now = DateTime.now();
    final timestamp = '${now.year.toString().padLeft(4, '0')}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')}_'
        '${now.hour.toString().padLeft(2, '0')}-${now.minute.toString().padLeft(2, '0')}';
    final filename = '$prefix\_${timestamp}.txt';
    final file = File(filename);
    await file.writeAsString(content, encoding: utf8);
    print('Relatório salvo em: ${file.path}');
  }
}

void printError(String message) {
  stderr.writeln(redText(message));
}

enum _HumidityType { average, max, min }
