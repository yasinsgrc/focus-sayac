import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:focussayac/domain/countdown/countdown_math.dart';
import 'package:focussayac/domain/exams/exam_providers.dart';
import 'package:focussayac/domain/widgets/home_widget_snapshot.dart';
import 'package:focussayac/services/notifications/notification_service.dart';
import 'package:focussayac/services/storage/app_database.dart';
import 'package:focussayac/services/storage/storage_providers.dart';
import 'package:focussayac/services/widgets/home_widget_sync.dart';

/// Widget'a giden hedef, uygulamanın saydığı anın **aynısı** olmalı (R14).
///
/// Hedef `dateUtc`nin günü + `timeOfDay`den yeniden kuruluyordu; `timeOfDay`
/// TR saati olduğu için sonuç 3 saat ileri kayıyor, widget her gün
/// 10:15-13:15 arasında uygulamadan bir gün fazla gösteriyordu.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test("widget'ın hedefi uygulamanın saydığı anla aynı", () async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final AppDatabase database = AppDatabase.forTesting(NativeDatabase.memory());
    addTearDown(database.close);
    final ProviderContainer container = ProviderContainer(
      overrides: [
        appDatabaseProvider.overrideWithValue(database),
        sharedPreferencesProvider.overrideWithValue(await SharedPreferences.getInstance()),
        notificationServiceProvider.overrideWithValue(NotificationService.disabled()),
      ],
    );
    addTearDown(container.dispose);
    container.listen(homeWidgetSnapshotProvider, (_, _) {});

    final Exam exam = (await container.read(activeExamProvider.future))!;
    final HomeWidgetSnapshot snapshot = container.read(homeWidgetSnapshotProvider)!;
    final DateTime target = snapshot.targetUtc!;
    expect(target.isAtSameMomentAs(exam.dateUtc), isTrue);

    // Yasin'in gördüğü an: sınav saatinden bir saat sonra uygulama 260'a
    // düşmüşken widget 261'de kalıyordu.
    final DateTime justAfterFlip =
        exam.dateUtc.toUtc().subtract(const Duration(days: 260, hours: 23));
    expect(daysTo(exam.dateUtc, justAfterFlip), 260);
    expect(daysTo(target, justAfterFlip), 260);
  });
}
