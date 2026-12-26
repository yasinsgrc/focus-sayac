import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:focussayac/core/icons/app_icons.dart';

import '../../domain/pomodoro/pomodoro_controller.dart';
import '../../domain/pomodoro/pomodoro_phase.dart';
import '../../l10n/gen/app_localizations.dart';
import '../router/route_paths.dart';
import '../theme/app_colors.dart';
import '../theme/app_motion.dart';
import '../theme/app_typography.dart';

enum AppNavTab { countdown, badges, stats, settings }

/// Aktif hapı rota geçişinde bir yuvadan diğerine uçuran ortak `Hero` etiketi.
///
/// Dört sekmenin her biri **ayrı bir rota** ve çubuk her rotada sıfırdan
/// kuruluyor; hap bu yüzden basit bir `AnimatedPositioned` ile kayamıyor.
/// `Hero` iki rotadaki hapı eşleştirip aradaki dikdörtgeni kendisi
/// enterpole ediyor — yuvaların genişliği de değişiyor (`flex: 16` ↔ `flex: 10`).
const String _kActivePillHeroTag = 'app-nav-active-pill';

/// Yüzen çubuğun ekranın altında kapladığı alan: 64px yükseklik + 18px alt
/// konum + nefes payı. Çubuğu gösteren ekranlar içeriklerinin altında bu
/// kadar boşluk bırakır, yoksa son öğe çubuğun altında kalıyor.
const double kBottomNavReservedSpace = 96;

/// Yüzen çubuğun ekranın altından yüksekliği, sistemin gezinme çubuğu yokken.
const double kBottomNavMargin = 18;

/// Sistemin gezinme çubuğu (üç düğme ya da hareket çizgisi) varken onun
/// üstünde bırakılan boşluk.
const double kBottomNavSystemGap = 10;

/// Yüzen çubuğun dört ekrandaki tek yuvası: eriyen şerit + çubuk.
///
/// Android 15'ten beri uygulama sistemin gezinme çubuğunun **altına** da
/// çiziyor. Çubuk sabit 18px'te dururken üç düğmeli gezinmede (48dp) yarısı
/// düğmelerin altında kalıyordu (DECISIONS R16). Konum artık cihazın bildirdiği
/// alt payın üstünden ölçülüyor; pay yoksa eski 18px aynen geçerli.
///
/// Gövdeler zaten `SafeArea` içinde olduğu için [kBottomNavReservedSpace]
/// değişmiyor: çubuk da gövde de aynı payın üstüne çıkıyor.
class BottomNavDock extends StatelessWidget {
  const BottomNavDock({required this.active, super.key});

  final AppNavTab active;

  /// Çubuğun alt kenarının ekranın altına uzaklığı.
  static double bottomOffset(BuildContext context) {
    final double inset = MediaQuery.viewPaddingOf(context).bottom;
    return inset + kBottomNavSystemGap > kBottomNavMargin ? inset + kBottomNavSystemGap : kBottomNavMargin;
  }

  @override
  Widget build(BuildContext context) {
    return Positioned(
      left: 0,
      right: 0,
      bottom: 0,
      child: Stack(
        alignment: Alignment.bottomCenter,
        children: <Widget>[
          const BottomNavScrim(),
          Padding(
            padding: EdgeInsets.fromLTRB(20, 0, 20, bottomOffset(context)),
            // Yönlendirme kuralı `navigateToNavTab`de: ekranların hepsi aynı
            // çubuğu gösterdiği için tek yer.
            child: BottomNavBar(
              active: active,
              onSelect: (AppNavTab tab) => navigateToNavTab(context, tab, current: active),
            ),
          ),
        ],
      ),
    );
  }
}

/// Yüzen çubuğun arkasında içeriği zemine doğru eriten şerit. Kaydırılan
/// gövde çubuğun altından aktığı için kartlar çubuğun hemen arkasında keskin
/// görünmesin; zeminin kendi renginden saydamına geçiyor (siyah-saydama değil,
/// yoksa arada kirli gri bir bant oluşur). Dokunuşları geçiriyor.
class BottomNavScrim extends StatelessWidget {
  const BottomNavScrim({super.key});

  @override
  Widget build(BuildContext context) {
    final Color bg = Theme.of(context).extension<AppColors>()!.bg;
    return IgnorePointer(
      child: Container(
        height: kBottomNavReservedSpace + 24 + MediaQuery.viewPaddingOf(context).bottom,
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: <Color>[bg.withValues(alpha: 0), bg.withValues(alpha: 0.94)],
            stops: const <double>[0, 0.55],
          ),
        ),
      ),
    );
  }
}

/// Bir sekme seçimini rota işlemine çevirir. Dört ekran da aynı çubuğu
/// gösterdiği için kural tek yerde duruyor: Ekran 02 (geri sayım) yığının
/// kökü, diğer sekmeler onun üstünde **tek** bir kat. Kökte değilken
/// `pushReplacement` kullanılması sekmeler arasında dolaşırken yığının
/// sınırsız büyümesini — ve sistem geri tuşunun onlarca kez basılmasını
/// gerektirmesini — engelliyor.
void navigateToNavTab(BuildContext context, AppNavTab tab, {required AppNavTab current}) {
  // Aktif sekme hap olarak çizilir; yine de dokunulabilir olduğu için
  // kendi üstüne ikinci bir kopya açmaması burada garanti ediliyor.
  if (tab == current) return;
  if (tab == AppNavTab.countdown) {
    context.go(RoutePaths.countdown);
    return;
  }
  final String path = switch (tab) {
    // Yukarıda erken dönülüyor; `switch` yine de her dalı istiyor.
    AppNavTab.countdown => RoutePaths.countdown,
    AppNavTab.badges => RoutePaths.badges,
    AppNavTab.stats => RoutePaths.stats,
    AppNavTab.settings => RoutePaths.settings,
  };
  if (current == AppNavTab.countdown) {
    context.push(path);
  } else {
    context.pushReplacement(path);
  }
}

/// Çubuktaki odak yuvasının eylemi: seans yoksa başlatır, sürüyorsa üstüne
/// çıkar (madde 28).
///
/// Sekmelerin kuralı gibi bu da tek yerde duruyor — dört ekranın dördü de aynı
/// çubuğu gösterdiği için eylemi her birine ayrı ayrı bağlamak aynı kararı
/// dörde kopyalamak olurdu.
///
/// `startFocus` yalnızca faz **boştayken** çağrılıyor: sürmekte olan bir seansın
/// (ya da molanın) üstünde ikinci kez çağırmak sayacı sıfırlardı. Boş değilken
/// yuva bir "devam et" düğmesine dönüşüyor; Ekran 02'nin aktif seansı kurtaran
/// yönlendirmesiyle aynı davranış.
///
/// Rota `push` — `pushReplacement` değil: odak ekranı bir sekme değil, bulunulan
/// ekranın üstüne binen bir kat. Seans bitip `pop` edildiğinde kullanıcı
/// başladığı yere (rozetler, veriler, ayarlar) geri düşüyor.
Future<void> startFocusFromNav(BuildContext context, WidgetRef ref) async {
  if (ref.read(pomodoroControllerProvider) is PomodoroIdle) {
    await ref.read(pomodoroControllerProvider.notifier).startFocus();
  }
  if (context.mounted) await context.push(RoutePaths.focusSession);
}

/// Ekranlar arası ortak yüzen alt gezinme çubuğu. Prototipte yalnızca
/// Ekran 02 ve Ekran 06'da vardı; o iki ekran diğer üçüne götürüp geri
/// getirmediği için gezinme tek yönlü kalıyordu. Artık dört sekmenin
/// hepsinde görünüyor, dolayısıyla her yuvanın aktif hâli için bir "hap"
/// tanımı var.
///
/// Beş yuvanın dördü sekme, biri **eylem** (madde 28): eski `storyCard`
/// yuvasının yerinde artık odak seansını başlatan düğme duruyor. `Consumer`
/// olmasının tek sebebi bu — eylem `pomodoroControllerProvider`ı okuyor,
/// bkz. [startFocusFromNav].
class BottomNavBar extends ConsumerWidget {
  const BottomNavBar({required this.active, super.key, this.onSelect});

  final AppNavTab active;
  final ValueChanged<AppNavTab>? onSelect;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final AppColors colors = Theme.of(context).extension<AppColors>()!;
    final AppLocalizations l10n = AppLocalizations.of(context);

    // Prototip v2 satır 108-115 / 277-283: 5 yuva, aktif olan `flex:1.6`,
    // diğerleri `flex:1`. Yuva sayısı ve flex oranları madde 28'de de
    // korunuyor — değişen tek şey ikinci yuvanın ne yaptığı: "alev" artık
    // Ekran 05'e giden bir sekme değil, odak seansını başlatan eylem.
    final List<_NavSlot> slots = <_NavSlot>[
      _NavSlot(
        tab: AppNavTab.countdown,
        icon: AppIconsRegular.timer,
        label: l10n.navCountdown,
        pill: _PillStyle.forRole(
          colors: colors,
          label: l10n.navCountdown,
          icon: AppIconsFill.timer,
          role: colors.accent400,
          deep: colors.accent900,
          darkStart: colors.accent400.withValues(alpha: 0.55),
          darkForeground: const Color(0xFFF5F4FF),
        ),
      ),
      _NavSlot(
        tab: AppNavTab.badges,
        icon: AppIconsRegular.medal,
        label: l10n.badgesTitle,
        pill: _PillStyle.forRole(
          colors: colors,
          label: l10n.badgesTitle,
          icon: AppIconsFill.medal,
          role: colors.mint,
          deep: colors.mintDeep,
          darkStart: colors.mint.withValues(alpha: 0.45),
          darkForeground: const Color(0xFFD6FFF2),
        ),
      ),
      _NavSlot(
        tab: AppNavTab.stats,
        icon: AppIconsRegular.chartBar,
        label: l10n.navStats,
        pill: _PillStyle.forRole(
          colors: colors,
          label: l10n.navStats,
          icon: AppIconsFill.chartBar,
          role: colors.sky,
          deep: colors.skyDeep,
          // Tek opak başlangıç: diğer dördünün aksine prototipte burada
          // saydam bir sky değil, kendi mavisi yazılıydı.
          darkStart: const Color(0xFF1D466E),
          darkForeground: const Color(0xFFD7ECFF),
        ),
      ),
      // Ayarların bir renk rolü yok (ateş/veri/başarı gibi bir anlamı da);
      // hapı bu yüzden nötr — vurgu değil yalnızca "buradasın" işareti.
      _NavSlot(
        tab: AppNavTab.settings,
        icon: AppIconsRegular.gear,
        label: l10n.settingsTitle,
        pill: _PillStyle(
          label: l10n.settingsTitle,
          icon: AppIconsFill.gear,
          gradient: <Color>[colors.neutral800, colors.neutral900],
          foreground: colors.neutral300,
        ),
      ),
    ];

    return Container(
      height: 64,
      padding: const EdgeInsets.symmetric(horizontal: 8),
      decoration: BoxDecoration(
        color: colors.surfaceNav,
        borderRadius: BorderRadius.circular(26),
        border: Border.all(color: colors.divider),
      ),
      // Dokunma geri bildirimi çubuğun **kendi** zemininde çizilsin diye
      // saydam bir `Material`: onsuz dalga Scaffold'un materyaline düşüyor ve
      // çubuğun opak arka planının altında kalıp hiç görünmüyordu.
      child: Material(
        type: MaterialType.transparency,
        child: Row(
          children: <Widget>[
            // Sayaç yuvası, sonra eylem, sonra kalan üç sekme: prototipteki
            // sıra (timer/alev/madalya/grafik/dişli) olduğu gibi duruyor.
            _tabSlot(context, slots.first, colors),
            Expanded(
              flex: 10,
              child: _FocusActionSlot(
                colors: colors,
                label: l10n.navFocus,
                onTap: () => unawaited(startFocusFromNav(context, ref)),
              ),
            ),
            for (final _NavSlot slot in slots.skip(1)) _tabSlot(context, slot, colors),
          ],
        ),
      ),
    );
  }

  /// Bir sekme yuvası: aktifse hap (`flex:16`), değilse ikon (`flex:10`).
  Widget _tabSlot(BuildContext context, _NavSlot slot, AppColors colors) {
    if (slot.tab == active) {
      return Expanded(flex: 16, child: _heroPill(context, slot.pill));
    }
    return Expanded(
      flex: 10,
      child: _NavIcon(
        icon: slot.icon,
        label: slot.label,
        colors: colors,
        onTap: onSelect == null ? null : () => onSelect!(slot.tab),
      ),
    );
  }
}

/// Çubuğun tek eylem yuvası — odak seansını başlatır (madde 28).
///
/// Boyası Ekran 02'nin birincil düğmesinin küçültülmüş hâli: köz kenarlık,
/// yukarıdan aşağı sönen `emberDeep` gradyanı, dolu `play` ikonu. Aynı eylemin
/// iki yüzeyde aynı görünmesi kasıtlı — kullanıcı çubuktaki yuvayı tanımak için
/// öğrenmek zorunda kalmıyor.
///
/// Etiketi yok: yuva payı beşte bir ve `ODAKLAN` orada okunmaz boyuta inerdi.
/// Ekran okuyucuya adı `Semantics` ile veriliyor, pasif sekmelerdeki kalıbın
/// aynısı.
class _FocusActionSlot extends StatelessWidget {
  const _FocusActionSlot({required this.colors, required this.label, required this.onTap});

  final AppColors colors;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: label,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(18),
        // Dokunma hedefi `_NavIcon` ile aynı 48px; görünen kutu dikey 1px'lik
        // kenar payıyla aktif hapın 46px'ine iniyor.
        child: SizedBox(
          height: _NavIcon.minTapHeight,
          child: Container(
            margin: const EdgeInsets.symmetric(horizontal: 2, vertical: 1),
            alignment: Alignment.center,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(18),
              border: Border.all(color: colors.ember),
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: <Color>[colors.emberDeep, colors.emberDeep.withValues(alpha: 0)],
              ),
            ),
            child: Icon(AppIconsFill.play, size: 19, color: colors.ember),
          ),
        ),
      ),
    );
  }
}

/// Aktif hapı uçuşa hazırlar. "Hareketi azalt" açıkken `Hero` hiç kurulmuyor:
/// uçuş rota animasyonuna bağlı ve o animasyon sıfır süreli olsa bile
/// erişilebilirlik kapısının tek yerde ve okunur durması `AppMotion`ın kuralı.
Widget _heroPill(BuildContext context, _PillStyle style) {
  final Widget pill = _ActiveTabPill(style: style);
  if (AppMotion.respectingMotion(context, AppMotion.base) == Duration.zero) return pill;
  return Hero(tag: _kActivePillHeroTag, flightShuttleBuilder: _pillFlightShuttle, child: pill);
}

/// Uçuş sırasında hapın içeriği de değişiyor (etiket, ikon, gradyan), bu yüzden
/// varsayılan mekik yetmiyor: iki hap çapraz soluyor, dikdörtgeni `Hero` taşıyor.
///
/// `pop` uçuşlarında `animation` 1'den 0'a gidiyor; ilerleme her iki yönde de
/// 0 → 1 okunsun diye ters çevriliyor, yoksa geri dönüşte solma yönü şaşardı.
Widget _pillFlightShuttle(
  BuildContext flightContext,
  Animation<double> animation,
  HeroFlightDirection direction,
  BuildContext fromHeroContext,
  BuildContext toHeroContext,
) {
  final Animation<double> progress = direction == HeroFlightDirection.push
      ? animation
      : ReverseAnimation(animation);
  // Mekik uçuş boyunca `Navigator`ın `Overlay`inde çiziliyor — çubuğun kendi
  // `Material`ı ağacın o dalında yok. `AppTypography.label` `decoration`
  // vermediği için hapın etiketi `DefaultTextStyle`den miras alıyor ve orada
  // `WidgetsApp`in "bu metni bir Material'a koyun" geri düşüş biçimi duruyordu:
  // her sekme geçişinde etiket uçuş boyunca **sarı çift alt çizgiyle**
  // çiziliyordu. Saydam `Material` biçimi çubuktakiyle aynı hâle getiriyor.
  return Material(
    type: MaterialType.transparency,
    child: Stack(
      fit: StackFit.expand,
      children: <Widget>[
        FadeTransition(
          opacity: progress.drive(Tween<double>(begin: 1, end: 0).chain(CurveTween(curve: AppMotion.exit))),
          child: (fromHeroContext.widget as Hero).child,
        ),
        FadeTransition(
          opacity: progress.drive(CurveTween(curve: AppMotion.enter)),
          child: (toHeroContext.widget as Hero).child,
        ),
      ],
    ),
  );
}

class _NavSlot {
  const _NavSlot({required this.tab, required this.icon, required this.label, required this.pill});

  final AppNavTab tab;
  final IconData icon;

  /// Ekran okuyucunun okuduğu ad. Yuvalar prototipte etiketsiz (yalnızca ikon)
  /// olduğu için görsel bir karşılığı yok; metinler gittikleri ekranın kendi
  /// başlığından geliyor, yeni dize uydurulmuyor.
  final String label;

  /// Yuva aktifken çizilen hap. Beş sekmenin de kendi ekranı çubuğu
  /// gösterdiği için her yuvanın hapı var; opsiyonel değil.
  final _PillStyle pill;
}

class _PillStyle {
  const _PillStyle({required this.label, required this.icon, required this.gradient, required this.foreground});

  /// Renk rolü olan dört hap (sayaç/kart/rozet/veriler) için temaya duyarlı
  /// kurulum.
  ///
  /// Koyu temada hap, rol renginin **koyu** bir gradyanı; yazı o rolün açık
  /// tonu — prototipteki değerler [darkStart] ve [darkForeground] ile birebir
  /// korunuyor. Açık temada aynı gradyan neredeyse beyaza bittiği için o açık
  /// yazı kayboluyordu: gradyan seyreltiliyor (0.22) ve yazı rolün kendi koyu
  /// tonuna ([role]) düşüyor. Ayarlar hapının renk rolü olmadığı için bu
  /// fabrikayı kullanmıyor — nötr rampa zaten ters çevrildiğinden iki temada
  /// da doğru çalışıyor.
  factory _PillStyle.forRole({
    required AppColors colors,
    required String label,
    required IconData icon,
    required Color role,
    required Color deep,
    required Color darkStart,
    required Color darkForeground,
  }) {
    final bool isDark = colors.brightness == Brightness.dark;
    return _PillStyle(
      label: label,
      icon: icon,
      gradient: <Color>[isDark ? darkStart : role.withValues(alpha: 0.22), deep],
      foreground: isDark ? darkForeground : role,
    );
  }

  final String label;
  final IconData icon;
  final List<Color> gradient;
  final Color foreground;
}

class _ActiveTabPill extends StatelessWidget {
  const _ActiveTabPill({required this.style});

  final _PillStyle style;

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 46,
      margin: const EdgeInsets.symmetric(horizontal: 2),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(18),
        gradient: LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: style.gradient),
      ),
      padding: const EdgeInsets.symmetric(horizontal: 6),
      // Hapın genişliği çubuğun beşte birinden pay alıyor; dar ekranlarda
      // "VERİLER" etiketi bu paya sığmayabiliyor. Kırpmak yerine küçültmek
      // prototipe daha yakın — ikon ve etiket her zaman tam görünür.
      child: FittedBox(
        fit: BoxFit.scaleDown,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Icon(style.icon, size: 19, color: style.foreground),
            const SizedBox(width: 7),
            Text(
              style.label,
              style: AppTypography.label(
                  fontSize: AppTextSize.sm, weight: FontWeight.w600, color: style.foreground),
            ),
          ],
        ),
      ),
    );
  }
}

class _NavIcon extends StatelessWidget {
  const _NavIcon({required this.icon, required this.label, required this.colors, required this.onTap});

  final IconData icon;
  final String label;
  final AppColors colors;
  final VoidCallback? onTap;

  /// Materyal'in en küçük dokunma hedefi. `Row` çapraz eksende gevşek sınır
  /// verdiği için `InkWell` daha önce 21px'lik ikonun boyuna küçülüyordu:
  /// 64px'lik çubuğun ortasında yalnızca 21px'lik bir şerit dokunuyordu.
  /// Odak eylemi de aynı ölçüyü kullanıyor ([_FocusActionSlot]).
  static const double minTapHeight = 48;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: label,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(18),
        // Genişlik `Expanded`ten sıkı geliyor; yalnızca yükseklik açıkça
        // veriliyor. İkon boyutu (21px) prototipteki gibi kalıyor, büyüyen tek
        // şey görünmeyen dokunma alanı.
        child: SizedBox(
          height: minTapHeight,
          child: Icon(icon, size: 21, color: colors.neutral600),
        ),
      ),
    );
  }
}
