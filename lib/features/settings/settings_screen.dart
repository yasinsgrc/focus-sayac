import 'dart:async';

import 'package:drift/drift.dart' show Value;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:in_app_purchase/in_app_purchase.dart';
import 'package:focussayac/core/icons/app_icons.dart';

import '../../core/theme/app_colors.dart';
import '../../core/theme/app_typography.dart';
import '../../core/widgets/app_toast.dart';
import '../../core/widgets/bottom_nav_bar.dart';
import '../../core/widgets/rise_in.dart';
import '../../domain/exams/exam_providers.dart';
import '../../domain/notifications/notification_access.dart';
import '../../domain/review/app_review_service.dart';
import '../../domain/settings/app_data_reset_service.dart';
import '../../domain/settings/settings_providers.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../services/consent/consent_service.dart';
import '../../services/purchase/purchase_service.dart';
import '../../services/storage/app_database.dart';
import '../../services/storage/storage_enums.dart';
import '../../services/storage/storage_providers.dart';
import '../countdown/widgets/exam_picker_sheet.dart';

/// SPEC.md Ekran 07 slider sınırları — varsayılanlar (25/5/15) kolonların
/// kendi varsayılanı olduğu için burada tekrar edilmiyor (`tables.dart`).
const int kFocusMinutesMin = 5;
const int kFocusMinutesMax = 90;
const int kBreakMinutesMin = 1;
const int kBreakMinutesMax = 30;

/// Haftalık hedef **saat** cinsinden seçiliyor (depolama yine dakika).
/// Taban 0 = kapalı: hedefi olmayan kullanıcı Ekran 02'de hiçbir çubuk
/// görmüyor. Tavan 30 sa (~4.3 sa/gün) slider'ın çözünürlüğünü kullanılabilir
/// tutuyor — daha yükseği bir haftalık hedef değil, bir dilek olurdu.
const int kWeeklyGoalHoursMin = 0;
const int kWeeklyGoalHoursMax = 30;

/// Ekran 07 — ayarlar. Prototip v2 satır 287-315 birebir. Prototipte alt
/// gezinme çubuğu yoktu (Ekran 04 ile aynı durum, Faz 7 kararı); artık çubuk
/// burada da var, yani sistem geri hareketi tek çıkış yolu değil.
class SettingsScreen extends ConsumerStatefulWidget {
  const SettingsScreen({super.key});

  @override
  ConsumerState<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends ConsumerState<SettingsScreen> with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) => _refreshNotificationAccess());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Telefonun bildirim ayarlarından dönülmüş olabilir.
    if (state == AppLifecycleState.resumed) _refreshNotificationAccess();
  }

  void _refreshNotificationAccess() {
    if (mounted) unawaited(ref.read(notificationAccessProvider.notifier).refresh());
  }

  /// Anahtar iki koşulun birden göstergesi: uygulamanın tercihi ve telefonun
  /// izni (R16). Telefon kapalı tutuyorsa dokunuş tercihi kapatmıyor, izni
  /// açtırıyor.
  Future<void> _toggleNotifications(AppSettingsTableData settings) async {
    final bool allowed = ref.read(notificationAccessProvider);
    if (settings.notificationsEnabled && allowed) {
      await _write(const AppSettingsTableCompanion(notificationsEnabled: Value<bool>(false)));
      return;
    }
    await _write(const AppSettingsTableCompanion(notificationsEnabled: Value<bool>(true)));
    if (!allowed && mounted) await ref.read(notificationAccessProvider.notifier).enable();
  }

  // Sürükleme sırasındaki anlık değerler. `appSettingsProvider` akışı her
  // yazımdan sonra yeniden yayınlıyor ama sürüklerken her karede DB'ye yazmak
  // gereksiz; parmak kalkınca (`onChangeEnd`) bir kez yazılıyor ve o ana kadar
  // gösterilen değer buradan geliyor. Ekran kapanınca durum da gidiyor,
  // yeniden açıldığında değer yine ayardan okunuyor.
  int? _focusMinutes;
  int? _shortBreakMinutes;
  int? _longBreakMinutes;

  /// Diğer üçünden farklı olarak **saat** — slider'ın birimi o.
  int? _weeklyGoalHours;

  Future<void> _write(AppSettingsTableCompanion changes) {
    return ref.read(appSettingsDaoProvider).updateSettings(changes);
  }

  @override
  Widget build(BuildContext context) {
    final AppColors colors = Theme.of(context).extension<AppColors>()!;
    final AsyncValue<AppSettingsTableData> settingsAsync = ref.watch(appSettingsProvider);

    return Scaffold(
      backgroundColor: colors.bg,
      body: Stack(
        children: <Widget>[
          SafeArea(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(26, 6, 26, 0),
              child: settingsAsync.when(
                data: _buildContent,
                loading: () => const Center(child: CircularProgressIndicator()),
                error: (Object error, StackTrace stackTrace) => Center(
                  child: Text(
                    AppLocalizations.of(context).settingsLoadError,
                    style: AppTypography.body(fontSize: AppTextSize.lg, color: colors.neutral500),
                  ),
                ),
              ),
            ),
          ),
          const BottomNavDock(active: AppNavTab.settings),
        ],
      ),
    );
  }

  Widget _buildContent(AppSettingsTableData settings) {
    final AppColors colors = Theme.of(context).extension<AppColors>()!;
    final AppLocalizations l10n = AppLocalizations.of(context);
    final int focus = _focusMinutes ?? settings.focusMinutes;
    final int shortBreak = _shortBreakMinutes ?? settings.shortBreakMinutes;
    final int longBreak = _longBreakMinutes ?? settings.longBreakMinutes;
    // Kolon dakika tutuyor, slider saat gösteriyor. Tam bölünmeyen bir değer
    // (ör. eski bir kurulumdan 90 dk) aşağı yuvarlanıyor — kullanıcı slider'a
    // dokunduğu anda değer yine tam saate oturuyor.
    final int weeklyGoalHours = _weeklyGoalHours ?? settings.weeklyGoalMinutes ~/ 60;
    final Exam? activeExam = ref.watch(activeExamProvider).value;

    return SingleChildScrollView(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          const SizedBox(height: 8),
          RiseIn(
            child: Text(
              l10n.settingsTitle,
              style: AppTypography.display(
                  fontSize: AppTextSize.hero, weight: FontWeight.w700, color: colors.text),
            ),
          ),
          const SizedBox(height: 16),
          RiseIn(
            delay: RiseIn.step,
            child: Container(
              padding: const EdgeInsets.all(18),
              decoration: BoxDecoration(
                color: colors.surfaceCardSoft,
                borderRadius: BorderRadius.circular(26),
                border: Border.fromBorderSide(BorderSide(color: colors.hairline)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  Text(
                    l10n.settingsDurationsSection,
                    style: AppTypography.kicker(fontSize: AppTextSize.kicker, color: colors.neutral600),
                  ),
                  const SizedBox(height: 14),
                  _DurationSlider(
                    label: l10n.settingsFocusDuration,
                    value: focus,
                    valueLabel: l10n.settingsMinutesValue(focus),
                    min: kFocusMinutesMin,
                    max: kFocusMinutesMax,
                    tint: colors.ember,
                    onChanged: (int value) => setState(() => _focusMinutes = value),
                    onChangeEnd: (int value) => _write(AppSettingsTableCompanion(focusMinutes: Value<int>(value))),
                  ),
                  const SizedBox(height: 14),
                  _DurationSlider(
                    label: l10n.settingsShortBreak,
                    value: shortBreak,
                    valueLabel: l10n.settingsMinutesValue(shortBreak),
                    min: kBreakMinutesMin,
                    max: kBreakMinutesMax,
                    tint: colors.mint,
                    onChanged: (int value) => setState(() => _shortBreakMinutes = value),
                    onChangeEnd: (int value) =>
                        _write(AppSettingsTableCompanion(shortBreakMinutes: Value<int>(value))),
                  ),
                  const SizedBox(height: 14),
                  _DurationSlider(
                    label: l10n.settingsLongBreak,
                    value: longBreak,
                    valueLabel: l10n.settingsMinutesValue(longBreak),
                    min: kBreakMinutesMin,
                    max: kBreakMinutesMax,
                    tint: colors.sky,
                    onChanged: (int value) => setState(() => _longBreakMinutes = value),
                    onChangeEnd: (int value) => _write(AppSettingsTableCompanion(longBreakMinutes: Value<int>(value))),
                  ),
                  const SizedBox(height: 14),
                  // Haftalık hedef (ROADMAP madde 24). Rengi `sky` çünkü hedef
                  // Ekran 06'nın haftalık penceresine bakıyor ve o pencerenin
                  // rengi orada da `sky`. Uzun molayla aynı tonu paylaşması
                  // sorun değil: ikisi farklı kavram grupları ve yan yana
                  // değiller (araya iki satır giriyor).
                  _DurationSlider(
                    label: l10n.settingsWeeklyGoal,
                    value: weeklyGoalHours,
                    valueLabel: weeklyGoalHours <= 0
                        ? l10n.settingsWeeklyGoalOff
                        : l10n.settingsWeeklyGoalHours(weeklyGoalHours),
                    min: kWeeklyGoalHoursMin,
                    max: kWeeklyGoalHoursMax,
                    tint: colors.sky,
                    onChanged: (int value) => setState(() => _weeklyGoalHours = value),
                    // Saat → dakika burada çevriliyor: kolon dakika tutuyor
                    // (`tables.dart`), slider saat gösteriyor.
                    onChangeEnd: (int value) =>
                        _write(AppSettingsTableCompanion(weeklyGoalMinutes: Value<int>(value * 60))),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 10),
          RiseIn(
            delay: RiseIn.step * 2,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(26),
              child: ColoredBox(
                // Satır aralarındaki 1px'lik boşluk bu zeminden görünüyor
                // (prototipteki `gap:1px` + kapsayıcı arka planı).
                color: colors.hairline,
                child: Column(
                  children: <Widget>[
                    _SettingsRow(
                      icon: AppIconsDuotone.bell,
                      iconColor: colors.accent400,
                      label: l10n.settingsNotifications,
                      value: '',
                      valueColor: colors.neutral500,
                      toggleValue: settings.notificationsEnabled && ref.watch(notificationAccessProvider),
                      onTap: () => unawaited(_toggleNotifications(settings)),
                    ),
                    _SettingsRow(
                      icon: AppIconsDuotone.speakerHigh,
                      iconColor: colors.accent400,
                      label: l10n.settingsSound,
                      value: '',
                      valueColor: colors.neutral500,
                      toggleValue: settings.soundEnabled,
                      onTap: () => _write(AppSettingsTableCompanion(soundEnabled: Value<bool>(!settings.soundEnabled))),
                    ),
                    _SettingsRow(
                      icon: AppIconsDuotone.vibrate,
                      iconColor: colors.accent400,
                      label: l10n.settingsHaptics,
                      value: '',
                      valueColor: colors.neutral500,
                      toggleValue: settings.hapticEnabled,
                      onTap: () => _write(AppSettingsTableCompanion(hapticEnabled: Value<bool>(!settings.hapticEnabled))),
                    ),
                    // Varsayılan kapalı (DECISIONS R12): sayaç kilit ekranında.
                    _SettingsRow(
                      icon: AppIconsDuotone.lightning,
                      iconColor: colors.accent400,
                      label: l10n.settingsKeepScreenOn,
                      value: '',
                      valueColor: colors.neutral500,
                      toggleValue: settings.keepScreenOn,
                      onTap: () => _write(AppSettingsTableCompanion(keepScreenOn: Value<bool>(!settings.keepScreenOn))),
                    ),
                    _SettingsRow(
                      icon: AppIconsDuotone.flame,
                      iconColor: colors.ember,
                      label: l10n.settingsStreakReminder,
                      value: '',
                      valueColor: colors.neutral500,
                      toggleValue: settings.streakReminderEnabled,
                      onTap: () => _write(
                        AppSettingsTableCompanion(streakReminderEnabled: Value<bool>(!settings.streakReminderEnabled)),
                      ),
                    ),
                    // Seri hatırlatmasının hemen altında: ikisi de ana
                    // "Bildirimler" anahtarının altındaki tip kapıları.
                    _SettingsRow(
                      icon: AppIconsDuotone.calendarCheck,
                      iconColor: colors.accent400,
                      label: l10n.settingsWeeklySummary,
                      value: '',
                      valueColor: colors.neutral500,
                      toggleValue: settings.weeklySummaryEnabled,
                      onTap: () => _write(
                        AppSettingsTableCompanion(
                          weeklySummaryEnabled: Value<bool>(!settings.weeklySummaryEnabled),
                        ),
                      ),
                    ),
                    _SettingsRow(
                      icon: AppIconsDuotone.circleHalf,
                      iconColor: colors.accent400,
                      label: l10n.settingsTheme,
                      value: _themeLabel(l10n, settings.themeMode),
                      valueColor: colors.neutral500,
                      // Üç durumlu ama yine **yerinde** değişiyor: her dokunuş
                      // bir sonraki moda geçiriyor (Sistem → Açık → Koyu →
                      // Sistem). Bu yüzden ok işareti yok — üstteki açık/kapalı
                      // satırlarıyla aynı kalıp, değerin kendisi hem durumu hem
                      // dokunmanın sonucunu gösteriyor.
                      onTap: () => _write(
                        AppSettingsTableCompanion(
                          themeMode: Value<AppThemeMode>(_nextThemeMode(settings.themeMode)),
                        ),
                      ),
                    ),
                    _SettingsRow(
                      icon: AppIconsDuotone.graduationCap,
                      iconColor: colors.sky,
                      label: l10n.settingsExamSelection,
                      value: activeExam?.name ?? l10n.settingsNoExamSelected,
                      valueColor: colors.neutral500,
                      showCaret: true,
                      onTap: () => showExamPickerSheet(context),
                    ),
                    _SettingsRow(
                      icon: AppIconsDuotone.clockCountdown,
                      iconColor: colors.neutral500,
                      label: l10n.settingsDayStartsAt,
                      // SPEC.md §5.3'ün gün sınırı — dokunulacak bir hedefi yok,
                      // bilgi satırı (bu yüzden `onTap: null` ve ok işareti yok).
                      value: '',
                      valueColor: colors.neutral500,
                      onTap: null,
                    ),
                    _SettingsRow(
                      icon: AppIconsDuotone.star,
                      iconColor: colors.ember,
                      label: l10n.settingsRateApp,
                      value: '',
                      valueColor: colors.neutral500,
                      showCaret: true,
                      onTap: _openStoreListing,
                    ),
                    _SettingsRow(
                      icon: AppIconsDuotone.info,
                      iconColor: colors.accent400,
                      label: l10n.settingsAbout,
                      value: '',
                      valueColor: colors.neutral500,
                      showCaret: true,
                      onTap: () => _showInfoDialog(title: l10n.settingsAboutTitle, body: l10n.settingsAboutBody),
                    ),
                    _SettingsRow(
                      icon: AppIconsDuotone.shieldCheck,
                      iconColor: colors.mint,
                      label: l10n.settingsPrivacy,
                      value: '',
                      valueColor: colors.neutral500,
                      showCaret: true,
                      onTap: () => _showInfoDialog(title: l10n.settingsPrivacyTitle, body: l10n.settingsPrivacyBody),
                    ),
                    // H3 — UMP şartı: AEA kullanıcısı onayını buradan geri
                    // çekebilir. Satır yalnızca UMP "gerekli" dediğinde var.
                    if (ref.watch(privacyOptionsRequiredProvider).value ?? false)
                      _SettingsRow(
                        icon: AppIconsDuotone.shieldCheck,
                        iconColor: colors.accent400,
                        label: l10n.settingsPrivacyOptions,
                        value: '',
                        valueColor: colors.neutral500,
                        showCaret: true,
                        onTap: _openPrivacyOptions,
                      ),
                    _SettingsRow(
                      icon: AppIconsDuotone.trash,
                      iconColor: colors.rose,
                      label: l10n.settingsResetData,
                      value: '',
                      valueColor: colors.neutral500,
                      showCaret: true,
                      onTap: _confirmReset,
                    ),
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(height: 10),
          RiseIn(delay: RiseIn.step * 3, child: _RemoveAdsRow(colors: colors)),
          const SizedBox(height: 10),
          RiseIn(delay: RiseIn.step * 3, child: _RestorePurchasesRow(colors: colors)),
          const SizedBox(height: 12),
          RiseIn(
            delay: RiseIn.step * 4,
            child: Padding(
              // Alt boşluk yüzen çubuğun kapladığı alan kadar: sorumluluk
              // metni çubuğun altında kalmadan sonuna kadar kaydırılabilmeli.
              padding: const EdgeInsets.only(bottom: kBottomNavReservedSpace),
              child: Text(
                l10n.settingsDisclaimer,
                style: AppTypography.body(fontSize: AppTextSize.sm, color: colors.neutral600),
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// Tema etiketleri açık/kapalı anahtarlarınkinden ayrı anahtarlar: ikisi de
  /// Türkçede "Açık" diyor ama biri "on", diğeri "light" — tek anahtara
  /// bağlanırsa ilerideki bir dil ya da metin değişikliği ikisini birden
  /// bozardı.
  static String _themeLabel(AppLocalizations l10n, AppThemeMode mode) => switch (mode) {
        AppThemeMode.system => l10n.settingsThemeSystem,
        AppThemeMode.light => l10n.settingsThemeLight,
        AppThemeMode.dark => l10n.settingsThemeDark,
      };

  static AppThemeMode _nextThemeMode(AppThemeMode mode) => switch (mode) {
        AppThemeMode.system => AppThemeMode.light,
        AppThemeMode.light => AppThemeMode.dark,
        AppThemeMode.dark => AppThemeMode.system,
      };

  Future<void> _openPrivacyOptions() async {
    await ref.read(consentServiceProvider).showPrivacyOptionsForm();
    if (mounted) ref.invalidate(privacyOptionsRequiredProvider);
  }

  Future<void> _openStoreListing() async {
    final bool opened = await ref.read(appReviewServiceProvider).openStoreListing();
    if (opened || !mounted) return;
    // Açık bir dokunuş sessizce yutulmamalı (mağaza uygulaması yoksa ya da
    // kanal yanıt vermezse `openStoreListing` false döner).
    showAppToast(
      context,
      message: AppLocalizations.of(context).settingsStoreOpenFailed,
      tone: AppToastTone.error,
    );
  }

  Future<void> _showInfoDialog({required String title, required String body}) {
    // Perde rengi `dialogTheme.barrierColor`dan geliyor (bkz. `app_theme.dart`).
    return showDialog<void>(
      context: context,
      builder: (BuildContext context) => _InfoDialog(title: title, body: body),
    );
  }

  Future<void> _confirmReset() async {
    final bool? confirmed = await showDialog<bool>(
      context: context,
      builder: (BuildContext context) => const _ResetConfirmDialog(),
    );
    if (confirmed != true) return;
    await ref.read(appDataResetServiceProvider).resetProgress();
    if (!mounted) return;
    showAppToast(context, message: AppLocalizations.of(context).settingsResetDone);
  }
}

/// Prototipteki süre satırı: solda etiket, sağda renkli değer, altında ince
/// ray + yuvarlak tutamak.
///
/// Değer **birimi** bileşenin dışında: [valueLabel] hazır metin olarak
/// veriliyor. Üç süre satırı dakikayı yazıyor, haftalık hedef saati ve 0'da
/// "Kapalı"yı — biri "dakika"ya çivili olsaydı hedef satırı bu bileşeni
/// kullanamaz, ikinci bir slider kopyası doğardı.
class _DurationSlider extends StatelessWidget {
  const _DurationSlider({
    required this.label,
    required this.value,
    required this.valueLabel,
    required this.min,
    required this.max,
    required this.tint,
    required this.onChanged,
    required this.onChangeEnd,
  });

  final String label;
  final int value;
  final String valueLabel;
  final int min;
  final int max;
  final Color tint;
  final ValueChanged<int> onChanged;
  final ValueChanged<int> onChangeEnd;

  @override
  Widget build(BuildContext context) {
    final AppColors colors = Theme.of(context).extension<AppColors>()!;
    // Kayıtlı değer sınırların dışında kalmış olsaydı (ör. sınırlar sonradan
    // daralırsa) `Slider` aralık dışı değerde assert atardı; gösterim
    // kırpılıyor, kullanıcı kaydırdığı anda değer aralığa giriyor.
    final double sliderValue = value.clamp(min, max).toDouble();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Row(
          crossAxisAlignment: CrossAxisAlignment.baseline,
          textBaseline: TextBaseline.alphabetic,
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: <Widget>[
            Text(label, style: AppTypography.label(fontSize: AppTextSize.md, color: colors.text)),
            Text(
              valueLabel,
              style: AppTypography.display(
                fontSize: AppTextSize.title,
                weight: FontWeight.w700,
                color: tint,
              ).copyWith(fontFeatures: const <FontFeature>[FontFeature.tabularFigures()]),
            ),
          ],
        ),
        SizedBox(
          height: 26,
          child: SliderTheme(
            data: SliderThemeData(
              trackHeight: 4,
              activeTrackColor: tint,
              inactiveTrackColor: colors.fillSubtle,
              thumbColor: tint,
              // Prototipin 18px'lik yuvarlak tutamağı: Material 3'ün varsayılan
              // çubuk tutamağı yerine açıkça yuvarlak şekil veriliyor.
              thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 9),
              overlayShape: const RoundSliderOverlayShape(overlayRadius: 18),
              overlayColor: tint.withValues(alpha: 0.16),
              // Prototipte tutamağın üstünde duran değer balonu yok.
              showValueIndicator: ShowValueIndicator.never,
            ),
            child: Slider(
              value: sliderValue,
              min: min.toDouble(),
              max: max.toDouble(),
              divisions: max - min,
              onChanged: (double v) => onChanged(v.round()),
              onChangeEnd: (double v) => onChangeEnd(v.round()),
            ),
          ),
        ),
      ],
    );
  }
}

class _SettingsRow extends StatelessWidget {
  const _SettingsRow({
    required this.icon,
    required this.iconColor,
    required this.label,
    required this.value,
    required this.valueColor,
    required this.onTap,
    this.showCaret = false,
    this.toggleValue,
  });

  final IconData icon;
  final Color iconColor;
  final String label;
  final String value;
  final Color valueColor;
  final VoidCallback? onTap;

  /// Prototip her satırın sonuna sağ ok koyuyor; ok yalnızca **başka bir yere
  /// götüren** satırlarda korundu. Yerinde değişen anahtarlarda (Bildirimler,
  /// Ses, Titreşim, Seri hatırlatması) ok olmayan bir hedefi vaat ederdi —
  /// orada "Açık/Kapalı" değerinin kendisi hem durumu hem dokunmanın sonucunu
  /// gösteriyor.
  final bool showCaret;

  /// Doluysa satır yerinde değişen bir anahtar: sağda gerçek bir `Switch`
  /// çiziliyor (PROJE_INCELEME §5.5 — "Açık/Kapalı" metni dokunulabilir
  /// görünmüyordu). Satırın tamamı da, anahtar da aynı [onTap]'i çağırıyor;
  /// ekran okuyucu satırı tek bir "anahtar, açık" öğesi olarak duyuyor.
  final bool? toggleValue;

  @override
  Widget build(BuildContext context) {
    final AppColors colors = Theme.of(context).extension<AppColors>()!;
    final bool? toggle = toggleValue;
    if (toggle != null) {
      return MergeSemantics(
        child: Material(
          color: colors.surfaceCardStrong,
          child: InkWell(
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(18, 6, 10, 6),
              child: Row(
                children: <Widget>[
                  Icon(icon, size: 20, color: iconColor),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Text(label, style: AppTypography.label(fontSize: AppTextSize.md, color: colors.text)),
                  ),
                  Switch(
                    value: toggle,
                    onChanged: onTap == null ? null : (_) => onTap!(),
                    activeThumbColor: colors.surfaceCardStrong,
                    activeTrackColor: colors.mint,
                    inactiveThumbColor: colors.neutral500,
                    inactiveTrackColor: colors.hairline,
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    }
    return Material(
      color: colors.surfaceCardStrong,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 16),
          child: Row(
            children: <Widget>[
              Icon(icon, size: 20, color: iconColor),
              const SizedBox(width: 14),
              Expanded(
                child: Text(label, style: AppTypography.label(fontSize: AppTextSize.md, color: colors.text)),
              ),
              if (value.isNotEmpty)
                Text(value, style: AppTypography.label(fontSize: AppTextSize.md, color: valueColor)),
              if (showCaret) ...<Widget>[
                const SizedBox(width: 10),
                Icon(AppIconsRegular.caretRight, size: 13, color: colors.neutral700),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// `pro_lifetime` ürün bilgisi. Mağaza yoksa / ülke desteklemiyorsa `null`
/// ve "Reklamları kaldır" satırı gizlenir.
final FutureProvider<ProductDetails?> _proProductProvider = FutureProvider.autoDispose<ProductDetails?>(
  (Ref ref) => ref.watch(purchaseServiceProvider).loadProLifetimeProduct(),
);

/// Geri yüklemeden sonra hakkın veritabanına düşmesi için beklenen süre.
/// `restorePurchases` tamamlanma sinyali vermiyor; süre dolarsa kesin bir
/// "bulunamadı" denmiyor, nötr mesaj gösteriliyor.
const Duration kRestoreResultTimeout = Duration(seconds: 8);

/// Testler satırları bu anahtarlarla buluyor.
const Key kRemoveAdsRowKey = Key('remove-ads-row');
const Key kRestorePurchasesRowKey = Key('restore-purchases-row');

/// SPEC §7.3 — "Reklamları kaldır". Durumlar: premium → "PRO ✓" (pasif);
/// ürün yok → gizli; ürün hazır → etiket + mağazanın yerel fiyatı; istek
/// gönderilirken spinner (çift dokunuş engelli). Fiyat koda yazılmıyor,
/// `ProductDetails.price` Play'in yerel biçimli metni.
class _RemoveAdsRow extends ConsumerStatefulWidget {
  const _RemoveAdsRow({required this.colors});

  final AppColors colors;

  @override
  ConsumerState<_RemoveAdsRow> createState() => _RemoveAdsRowState();
}

class _RemoveAdsRowState extends ConsumerState<_RemoveAdsRow> {
  bool _pending = false;

  Future<void> _buy() async {
    if (_pending) return;
    setState(() => _pending = true);
    try {
      // Sonuç akıştan gelir ve `isPremium`i yazar; burada yalnızca isteğin
      // gönderilmesi bekleniyor.
      await ref.read(purchaseServiceProvider).buyProLifetime();
    } finally {
      if (mounted) setState(() => _pending = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final AppColors colors = widget.colors;
    final AppLocalizations l10n = AppLocalizations.of(context);
    final bool isPremium = ref.watch(appSettingsProvider).value?.isPremium ?? false;
    if (isPremium) {
      return _PurchaseRowFrame(
        key: kRemoveAdsRowKey,
        colors: colors,
        label: l10n.settingsRemoveAds,
        labelColor: colors.neutral400,
        trailing: _Pill(
          colors: colors,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Text(
                l10n.settingsProActive,
                style: AppTypography.kicker(fontSize: AppTextSize.kicker, color: colors.mint),
              ),
              const SizedBox(width: 4),
              // "✓" Poppins subset'inde yok; metin olarak yazılsa sessizce
              // Roboto'ya düşerdi. Phosphor'un check glifi kullanılıyor.
              Icon(AppIconsRegular.check, size: 11, color: colors.mint),
            ],
          ),
        ),
      );
    }
    final ProductDetails? product = ref.watch(_proProductProvider).value;
    if (product == null) return const SizedBox.shrink(key: kRemoveAdsRowKey);
    return _PurchaseRowFrame(
      key: kRemoveAdsRowKey,
      colors: colors,
      label: l10n.settingsRemoveAds,
      labelColor: colors.text,
      onTap: _pending ? null : _buy,
      trailing: _pending
          ? _RowSpinner(colors: colors)
          : _Pill(
              colors: colors,
              child: Text(
                product.price,
                style: AppTypography.kicker(fontSize: AppTextSize.kicker, color: colors.ember),
              ),
            ),
    );
  }
}

/// Cihaz değiştiren kullanıcı için "Satın almayı geri yükle".
class _RestorePurchasesRow extends ConsumerStatefulWidget {
  const _RestorePurchasesRow({required this.colors});

  final AppColors colors;

  @override
  ConsumerState<_RestorePurchasesRow> createState() => _RestorePurchasesRowState();
}

class _RestorePurchasesRowState extends ConsumerState<_RestorePurchasesRow> {
  bool _pending = false;

  Future<void> _restore() async {
    if (_pending) return;
    final AppSettingsTableData current = await ref.read(appSettingsDaoProvider).getSettings();
    if (!mounted) return;
    if (current.isPremium) {
      showAppToast(context, message: AppLocalizations.of(context).settingsRestoreAlreadyPro);
      return;
    }
    setState(() => _pending = true);
    bool restored = false;
    try {
      await ref.read(purchaseServiceProvider).restorePurchases();
      // Geri yüklenen işlem akıştan asenkron düşüyor; bayrağın yazılması
      // kısa bir süre bekleniyor.
      restored = await ref
          .read(appSettingsDaoProvider)
          .watchSettings()
          .map((AppSettingsTableData settings) => settings.isPremium)
          .firstWhere((bool premium) => premium, orElse: () => false)
          .timeout(kRestoreResultTimeout, onTimeout: () => false);
    } finally {
      if (mounted) setState(() => _pending = false);
    }
    if (!mounted) return;
    final AppLocalizations l10n = AppLocalizations.of(context);
    showAppToast(
      context,
      message: restored ? l10n.settingsRestoreSuccess : l10n.settingsRestorePending,
      tone: AppToastTone.success,
    );
  }

  @override
  Widget build(BuildContext context) {
    final AppColors colors = widget.colors;
    return _PurchaseRowFrame(
      key: kRestorePurchasesRowKey,
      colors: colors,
      icon: AppIconsRegular.downloadSimple,
      label: AppLocalizations.of(context).settingsRestorePurchases,
      labelColor: colors.text,
      onTap: _pending ? null : _restore,
      trailing: _pending ? _RowSpinner(colors: colors) : null,
    );
  }
}

/// Prototipteki "Reklamları kaldır" satırının çerçevesi; geri yükleme satırı
/// da aynı görsel dili kullanıyor.
class _PurchaseRowFrame extends StatelessWidget {
  const _PurchaseRowFrame({
    super.key,
    required this.colors,
    required this.label,
    required this.labelColor,
    this.icon = AppIconsDuotone.sealCheck,
    this.trailing,
    this.onTap,
  });

  final AppColors colors;
  final String label;
  final Color labelColor;
  final IconData icon;
  final Widget? trailing;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final BorderRadius radius = BorderRadius.circular(24);
    return Material(
      type: MaterialType.transparency,
      child: InkWell(
        borderRadius: radius,
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 15),
          decoration: BoxDecoration(borderRadius: radius, border: Border.all(color: colors.borderStrong)),
          child: Row(
            children: <Widget>[
              Icon(icon, size: 21, color: colors.ember.withValues(alpha: 0.75)),
              const SizedBox(width: 13),
              Expanded(
                child: Text(label, style: AppTypography.label(fontSize: AppTextSize.md, color: labelColor)),
              ),
              ?trailing,
            ],
          ),
        ),
      ),
    );
  }
}

class _Pill extends StatelessWidget {
  const _Pill({required this.colors, required this.child});

  final AppColors colors;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(color: colors.fillFaint, borderRadius: BorderRadius.circular(999)),
      child: child,
    );
  }
}

class _RowSpinner extends StatelessWidget {
  const _RowSpinner({required this.colors});

  final AppColors colors;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 16,
      height: 16,
      child: CircularProgressIndicator(strokeWidth: 2, color: colors.ember),
    );
  }
}

class _InfoDialog extends StatelessWidget {
  const _InfoDialog({required this.title, required this.body});

  final String title;
  final String body;

  @override
  Widget build(BuildContext context) {
    final AppColors colors = Theme.of(context).extension<AppColors>()!;
    return Dialog(
      backgroundColor: colors.surfaceDialog,
      insetPadding: const EdgeInsets.symmetric(horizontal: 28),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(32),
        side: BorderSide(color: colors.borderSubtle),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(26, 28, 26, 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Text(
              title,
              style: AppTypography.display(fontSize: AppTextSize.titleLg, color: colors.text),
            ),
            const SizedBox(height: 12),
            // Gizlilik metni reklam/UMP bölümüyle birlikte kısa ekranlara
            // sığmıyor (Faz 15). `Flexible` + kaydırma olmadan `Column`
            // taşardı; kısa metinlerde ("Hakkında") davranış değişmiyor.
            Flexible(
              child: SingleChildScrollView(
                child: Text(body, style: AppTypography.body(fontSize: AppTextSize.md, color: colors.neutral400)),
              ),
            ),
            const SizedBox(height: 12),
            SizedBox(
              height: 44,
              child: TextButton(
                onPressed: () => Navigator.of(context).pop(),
                child: Text(
                  AppLocalizations.of(context).commonClose,
                  style: AppTypography.label(
                      fontSize: AppTextSize.md, weight: FontWeight.w500, color: colors.neutral500),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// SPEC.md Ekran 07 "Verileri sıfırla (onaylı)". Ekran 10'un iptal onayıyla
/// aynı görsel dil: rose kenarlık, önce güvenli seçenek.
class _ResetConfirmDialog extends StatelessWidget {
  const _ResetConfirmDialog();

  @override
  Widget build(BuildContext context) {
    final AppColors colors = Theme.of(context).extension<AppColors>()!;
    final AppLocalizations l10n = AppLocalizations.of(context);
    return Dialog(
      backgroundColor: colors.surfaceDialog,
      insetPadding: const EdgeInsets.symmetric(horizontal: 28),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(32),
        side: BorderSide(color: colors.rose.withValues(alpha: 0.28)),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(26, 30, 26, 22),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Icon(AppIconsDuotone.trash, size: 46, color: colors.rose),
            const SizedBox(height: 18),
            Text(
              l10n.settingsResetDialogTitle,
              style: AppTypography.display(
                  fontSize: AppTextSize.heading, weight: FontWeight.w700, color: colors.text),
            ),
            const SizedBox(height: 10),
            Text(
              l10n.settingsResetDialogBody,
              textAlign: TextAlign.center,
              style: AppTypography.body(fontSize: AppTextSize.md, color: colors.neutral400),
            ),
            const SizedBox(height: 20),
            SizedBox(
              height: 54,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  border: Border.all(color: colors.mint),
                  borderRadius: BorderRadius.circular(18),
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: <Color>[colors.mintDeep, colors.mintDeep.withValues(alpha: 0)],
                  ),
                ),
                child: Material(
                  type: MaterialType.transparency,
                  child: InkWell(
                    borderRadius: BorderRadius.circular(18),
                    onTap: () => Navigator.of(context).pop(false),
                    child: Center(
                      child: Text(
                        l10n.settingsResetDialogCancel,
                        style: AppTypography.label(
                            fontSize: AppTextSize.md, weight: FontWeight.w600, color: colors.mint),
                      ),
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(height: 8),
            SizedBox(
              width: double.infinity,
              height: 50,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  border: Border.all(color: colors.rose.withValues(alpha: 0.35)),
                  borderRadius: BorderRadius.circular(18),
                ),
                child: Material(
                  type: MaterialType.transparency,
                  child: InkWell(
                    borderRadius: BorderRadius.circular(18),
                    onTap: () => Navigator.of(context).pop(true),
                    child: Center(
                      child: Text(
                        l10n.settingsResetData,
                        style: AppTypography.label(
                            fontSize: AppTextSize.md, weight: FontWeight.w500, color: colors.rose),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
