import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:google_sign_in/google_sign_in.dart';
import 'plant_model.dart';
import 'services/storage_service.dart';
import 'services/gemini_service.dart';
import 'services/google_service.dart';

// ─── 登入頁面 ─────────────────────────────────────────────────────
class LoginScreen extends StatefulWidget {
  /// 登入成功後的回呼，傳入 context、載入的植物資料與使用者帳號資訊
  final void Function(
    BuildContext context,
    List<PlantItem> plants,
    GoogleSignInAccount user,
  ) onLogin;

  const LoginScreen({super.key, required this.onLogin});

  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen>
    with TickerProviderStateMixin {
  // ── 花園中的花朵配置 ──
  static const _gardenFlowers = [
    (emoji: '🌸', x: 0.0,    y: -115.0, size: 62.0, dur: 2200, amp: 10.0),
    (emoji: '🌺', x: -80.0,  y: -58.0,  size: 50.0, dur: 2600, amp:  8.0),
    (emoji: '🌻', x:  78.0,  y: -58.0,  size: 54.0, dur: 2400, amp:  9.0),
    (emoji: '🪷', x:   0.0,  y:  12.0,  size: 64.0, dur: 2800, amp:  7.0),
    (emoji: '🌷', x: -92.0,  y:  35.0,  size: 44.0, dur: 2000, amp: 11.0),
    (emoji: '🌼', x:  90.0,  y:  35.0,  size: 48.0, dur: 2300, amp:  9.5),
    (emoji: '🌿', x: -32.0,  y:  92.0,  size: 36.0, dur: 2700, amp:  6.0),
    (emoji: '🍃', x:  30.0,  y:  92.0,  size: 34.0, dur: 2500, amp:  7.5),
    (emoji: '🌱', x: -122.0, y:  -5.0,  size: 28.0, dur: 2100, amp:  8.0),
    (emoji: '🌱', x:  122.0, y:  -5.0,  size: 28.0, dur: 2900, amp:  8.5),
  ];

  late AnimationController _titleCtrl;
  late Animation<double>    _titleFade;
  late Animation<Offset>    _titleSlide;

  late AnimationController  _btnCtrl;
  late Animation<double>    _btnFade;

  late List<AnimationController> _flowerCtrls;
  late List<Animation<double>>   _flowerAnims;

  bool _isLoading = false;
  bool _autoLoginDone = false; // 自動登入嘗試是否完成

  @override
  void initState() {
    super.initState();

    _titleCtrl = AnimationController(
        vsync: this, duration: const Duration(milliseconds: 900));
    _titleFade = CurvedAnimation(parent: _titleCtrl, curve: Curves.easeOut);
    _titleSlide = Tween<Offset>(
            begin: const Offset(0, 0.3), end: Offset.zero)
        .animate(CurvedAnimation(parent: _titleCtrl, curve: Curves.easeOutCubic));

    _btnCtrl = AnimationController(
        vsync: this, duration: const Duration(milliseconds: 700));
    _btnFade = CurvedAnimation(parent: _btnCtrl, curve: Curves.easeOut);

    Future.delayed(const Duration(milliseconds: 300),
        () { if (mounted) _titleCtrl.forward(); });
    Future.delayed(const Duration(milliseconds: 750),
        () { if (mounted) _btnCtrl.forward(); });

    // ── 嘗試自動靜默登入 ────────────────────────────────────
    _autoLogin();

    _flowerCtrls = _gardenFlowers.asMap().entries.map((entry) {
      final flower = entry.value;
      final ctrl = AnimationController(
          vsync: this, duration: Duration(milliseconds: flower.dur));
      Future.delayed(Duration(milliseconds: entry.key * 160),
          () { if (mounted) ctrl.repeat(reverse: true); });
      return ctrl;
    }).toList();

    _flowerAnims = _gardenFlowers.asMap().entries.map((entry) {
      final flower = entry.value;
      return Tween<double>(begin: 0, end: -flower.amp).animate(
          CurvedAnimation(
              parent: _flowerCtrls[entry.key], curve: Curves.easeInOutSine));
    }).toList();
  }

  @override
  void dispose() {
    _titleCtrl.dispose();
    _btnCtrl.dispose();
    for (final c in _flowerCtrls) {
      c.dispose();
    }
    super.dispose();
  }

  // ── 自動靜默登入（App 開啟時執行）────────────────────────────
  Future<void> _autoLogin() async {
    try {
      final silentUser = await GoogleService.signInSilently();
      if (!mounted) return;
      if (silentUser != null) {
        // 靜默登入成功，直接還原資料並跳轉
        List<PlantItem> plants = [];
        String? restoredApiKey;
        try {
          final cloudJson = await GoogleService.restoreFromCloud();
          if (cloudJson != null) {
            final data = jsonDecode(cloudJson) as Map<String, dynamic>;
            restoredApiKey = data['gemini_api_key'] as String?;
            final plantsRaw = data['plants'] as String? ?? '[]';
            final List<dynamic> decoded = jsonDecode(plantsRaw);
            plants = decoded.map((e) => PlantItem.fromJson(e)).toList();
          }
        } catch (_) {}
        if (restoredApiKey != null && restoredApiKey.isNotEmpty) {
          await StorageService.saveApiKey(restoredApiKey);
        }
        if (plants.isEmpty) {
          plants = await StorageService.loadPlants();
        }
        await GeminiService.initAndDetectModel();
        if (mounted) {
          widget.onLogin(context, plants, silentUser);
          return;
        }
      }
    } catch (_) {}
    // 靜默登入失敗或尚未授權過 → 顯示登入按鈕
    if (mounted) setState(() => _autoLoginDone = true);
  }

  // ── 執行 Google 登入流程 ───────────────────────────────────────
  Future<void> _startGoogleLogin() async {
    setState(() => _isLoading = true);

    try {
      final user = await GoogleService.signIn();
      if (!mounted) return;

      if (user == null) {
        setState(() => _isLoading = false);
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('登入已取消，請重新點擊登入按鈕'),
            backgroundColor: Color(0xFF52796F),
          ),
        );
        return;
      }

      // 嘗試從雲端還原資料（含 API Key 與植物日記）
      List<PlantItem> plants = [];
      String? restoredApiKey;

      try {
        final cloudJson = await GoogleService.restoreFromCloud();
        if (cloudJson != null) {
          final data = jsonDecode(cloudJson) as Map<String, dynamic>;
          restoredApiKey = data['gemini_api_key'] as String?;
          final plantsRaw = data['plants'] as String? ?? '[]';
          final List<dynamic> decoded = jsonDecode(plantsRaw);
          plants = decoded.map((e) => PlantItem.fromJson(e)).toList();
          debugPrint('雲端還原成功：${plants.length} 筆植物資料');
        }
      } catch (e) {
        debugPrint('雲端還原失敗，改用本機資料: $e');
      }

      // 若雲端還原的 API Key 有效，存入本機
      if (restoredApiKey != null && restoredApiKey.isNotEmpty) {
        await StorageService.saveApiKey(restoredApiKey);
      }

      // 若雲端沒有資料，嘗試載入本機資料
      if (plants.isEmpty) {
        plants = await StorageService.loadPlants();
      }

      // 初始化模型偵測
      await GeminiService.initAndDetectModel();

      if (mounted) {
        setState(() => _isLoading = false);
        widget.onLogin(context, plants, user);
      }
    } catch (e) {
      if (mounted) {
        setState(() => _isLoading = false);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('登入失敗：$e'),
            backgroundColor: const Color(0xFFB85C5C),
          ),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Container(
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [
              Color(0xFF0D1F0D),
              Color(0xFF1A3A1A),
              Color(0xFF2D4A22),
              Color(0xFF3D6030),
            ],
            stops: [0.0, 0.28, 0.62, 1.0],
          ),
        ),
        child: SafeArea(
          child: Column(
            children: [
              const SizedBox(height: 44),

              // ── App 標題（淡入上滑）────────────────────────
              FadeTransition(
                opacity: _titleFade,
                child: SlideTransition(
                  position: _titleSlide,
                  child: Column(
                    children: [
                      Text(
                        '植人日記',
                        style: GoogleFonts.notoSansTc(
                          fontSize: 38,
                          fontWeight: FontWeight.w800,
                          color: Colors.white,
                          letterSpacing: 6,
                          shadows: [
                            Shadow(
                              color: Colors.black.withAlpha(80),
                              offset: const Offset(0, 3),
                              blurRadius: 10,
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        'Plant Diary',
                        style: GoogleFonts.notoSansTc(
                          fontSize: 13,
                          color: Colors.white.withAlpha(140),
                          letterSpacing: 5,
                        ),
                      ),
                    ],
                  ),
                ),
              ),

              // ── 花園 emoji 合集（飄浮微動畫）──────────────
              Expanded(
                child: Center(
                  child: SizedBox(
                    width: 290,
                    height: 310,
                    child: Stack(
                      alignment: Alignment.center,
                      children: List.generate(_gardenFlowers.length, (i) {
                        final flower = _gardenFlowers[i];
                        return AnimatedBuilder(
                          animation: _flowerAnims[i],
                          builder: (context, _) => Transform.translate(
                            offset: Offset(
                                flower.x, flower.y + _flowerAnims[i].value),
                            child: Text(
                              flower.emoji,
                              style: TextStyle(
                                fontSize: flower.size,
                                shadows: [
                                  Shadow(
                                    color: Colors.black.withAlpha(50),
                                    offset: const Offset(0, 3),
                                    blurRadius: 6,
                                  ),
                                ],
                              ),
                            ),
                          ),
                        );
                      }),
                    ),
                  ),
                ),
              ),

              // ── 底部登入按鈕區 ─────────────────────────────
              FadeTransition(
                opacity: _btnFade,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(28, 0, 28, 20),
                  child: Column(
                    children: [
                      // Google 登入按鈕
                      GestureDetector(
                        onTap: (_isLoading || !_autoLoginDone) ? null : _startGoogleLogin,
                        child: AnimatedContainer(
                          duration: const Duration(milliseconds: 150),
                          width: double.infinity,
                          padding: const EdgeInsets.symmetric(vertical: 18),
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(36),
                            color: Colors.white.withAlpha(38),
                            border: Border.all(
                              color: Colors.white.withAlpha(90),
                              width: 1.5,
                            ),
                            boxShadow: [
                              BoxShadow(
                                color: Colors.white.withAlpha(12),
                                blurRadius: 24,
                                spreadRadius: 2,
                              ),
                            ],
                          ),
                          child: (_isLoading || !_autoLoginDone)
                              ? const Center(
                                  child: SizedBox(
                                    width: 22,
                                    height: 22,
                                    child: CircularProgressIndicator(
                                      color: Colors.white,
                                      strokeWidth: 2.5,
                                    ),
                                  ),
                                )
                              : Row(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  children: [
                                    // Google 標誌
                                    Container(
                                      width: 24,
                                      height: 24,
                                      decoration: const BoxDecoration(
                                        color: Colors.white,
                                        shape: BoxShape.circle,
                                      ),
                                      alignment: Alignment.center,
                                      child: const Text('G',
                                          style: TextStyle(
                                            fontSize: 14,
                                            fontWeight: FontWeight.bold,
                                            color: Color(0xFF4285F4),
                                          )),
                                    ),
                                    const SizedBox(width: 12),
                                    Text(
                                      '使用 Google 帳號登入',
                                      style: GoogleFonts.notoSansTc(
                                        fontSize: 17,
                                        fontWeight: FontWeight.w600,
                                        color: Colors.white,
                                        letterSpacing: 1.0,
                                      ),
                                    ),
                                  ],
                                ),
                        ),
                      ),
                      const SizedBox(height: 16),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Icon(Icons.lock_outline_rounded,
                              size: 12, color: Colors.white.withAlpha(100)),
                          const SizedBox(width: 5),
                          Text(
                            '資料儲存於本機與您個人的 Google 雲端',
                            style: TextStyle(
                              fontSize: 11,
                              color: Colors.white.withAlpha(110),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 28),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
