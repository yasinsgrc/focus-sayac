import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart' hide isNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:focussayac/services/storage/app_database.dart';
import 'package:focussayac/services/storage/exam_json_models.dart';
import 'package:focussayac/services/storage/storage_enums.dart';

/// Resmî 2027 takvimi açıklanınca seed dosyası güncellendi. İlk kurulumda
/// eski tarihleri yazmış cihazlar güncellemeyi alınca `refreshSeedPresets`
/// yalnızca hâlâ seed kaynaklı satırları tazelemeli.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late AppDatabase db;

  setUp(() {
    db = AppDatabase.forTesting(NativeDatabase.memory());
  });

  tearDown(() async {
    await db.close();
  });

  List<ExamJsonEntry> seedEntries() {
    final Map<String, Object?> payload =
        jsonDecode(File('assets/data/exam_dates.json').readAsStringSync())
            as Map<String, Object?>;
    return parseExamJsonPayload(payload);
  }

  Future<void> makeStale(String key, DateTime oldDate) async {
    await (db.update(db.exams)..where(($ExamsTable e) => e.presetKey.equals(key))).write(
      ExamsCompanion(
        dateUtc: Value<DateTime>(oldDate),
        verifiedAt: Value<DateTime?>(DateTime.utc(2026, 8)),
      ),
    );
  }

  test('seed dosyası resmî 2027 takvimiyle uyumlu', () {
    final Map<String, DateTime> byKey = <String, DateTime>{
      for (final ExamJsonEntry e in seedEntries()) e.key: e.dateUtc,
    };
    // ÖSYM 2027 takvimi (28.10.2026): YKS 19-20 Haziran, KPSS Lisans GY-GK
    // 12 Eylül, ALES/1 18 Nisan. MEB 2027 takvimi (30.10.2026): LGS 13 Haziran.
    // Karşılaştırma Türkiye saatiyle (UTC+3) yapılır.
    DateTime tr(String key) => byKey[key]!.add(const Duration(hours: 3));
    expect(tr('yks'), DateTime.utc(2027, 6, 19, 10, 15));
    expect(tr('lgs'), DateTime.utc(2027, 6, 13, 9, 30));
    expect(tr('kpss_lisans'), DateTime.utc(2027, 9, 12, 10, 15));
    expect(tr('ales'), DateTime.utc(2027, 4, 18, 10, 15));
  });

  test('eski seed satırları yeni tarihe taşınır', () async {
    await makeStale('yks', DateTime.utc(2027, 6, 20, 7, 15));
    await makeStale('kpss_lisans', DateTime.utc(2027, 7, 11, 6, 45));

    final int updated = await db.examDao.refreshSeedPresets(seedEntries());

    expect(updated, 2);
    final Exam yks = (await db.examDao.getPresetExamByKey('yks'))!;
    expect(yks.dateUtc, DateTime.utc(2027, 6, 19, 7, 15));
    expect(yks.source, ExamSourceType.seed);
    final Exam kpss = (await db.examDao.getPresetExamByKey('kpss_lisans'))!;
    expect(kpss.dateUtc, DateTime.utc(2027, 9, 12, 7, 15));
  });

  test('ikinci çağrı hiçbir şeyi değiştirmez', () async {
    await makeStale('yks', DateTime.utc(2027, 6, 20, 7, 15));
    await db.examDao.refreshSeedPresets(seedEntries());

    expect(await db.examDao.refreshSeedPresets(seedEntries()), 0);
  });

  test('uzak override yazmış satıra dokunulmaz', () async {
    final DateTime remoteDate = DateTime.utc(2027, 6, 26, 7, 15);
    await db.examDao.upsertPresetExam(
      key: 'yks',
      name: 'YKS',
      subtitle: 'TYT + AYT',
      dateUtc: remoteDate,
      timeOfDay: '10:15',
      accentRole: ExamAccentRole.ember,
      verifiedAt: DateTime.utc(2026, 1),
    );

    await db.examDao.refreshSeedPresets(seedEntries());

    final Exam yks = (await db.examDao.getPresetExamByKey('yks'))!;
    expect(yks.source, ExamSourceType.remote);
    expect(yks.dateUtc, remoteDate);
  });

  test('kullanıcı sınavlarına dokunulmaz', () async {
    final DateTime userDate = DateTime.utc(2027, 3, 1, 7);
    final int id = await db.examDao.insertUserExam(
      name: 'Deneme',
      subtitle: null,
      dateUtc: userDate,
      timeOfDay: '10:00',
      accentRole: ExamAccentRole.accent,
    );

    await db.examDao.refreshSeedPresets(seedEntries());

    expect((await db.examDao.getExamById(id))!.dateUtc, userDate);
  });
}
