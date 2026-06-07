import 'dart:convert';
import 'dart:ui';
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:google_sign_in/google_sign_in.dart';
import 'package:image_picker/image_picker.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'plant_model.dart';
import 'plant_detail_screen.dart';
import 'login_screen.dart';
import 'services/gemini_service.dart';
import 'services/google_service.dart';
import 'services/storage_service.dart';
import 'widgets/api_key_setup_screen.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const PlantDiaryApp());
}

class AppScrollBehavior extends MaterialScrollBehavior {
  const AppScrollBehavior();

  @override
  Set<PointerDeviceKind> get dragDevices => {
        PointerDeviceKind.touch,
        PointerDeviceKind.mouse,
        PointerDeviceKind.trackpad,
      };
}

class PlantDiaryApp extends StatelessWidget {
  const PlantDiaryApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: '植人日記',
      scrollBehavior: const AppScrollBehavior(),
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        textTheme: GoogleFonts.notoSansTcTextTheme(),
        colorScheme: ColorScheme.fromSeed(
          seedColor: const Color(0xFF2D4A22),
          brightness: Brightness.light,
        ),
        useMaterial3: true,
        scaffoldBackgroundColor: const Color(0xFFF9FAF9),
      ),
      home: LoginScreen(
        onLogin: (ctx, plants, user) => Navigator.of(ctx).pushReplacement(
          MaterialPageRoute(
            builder: (_) => HomePage(initialPlants: plants, googleUser: user),
          ),
        ),
      ),
    );
  }
}

// ─── 首頁 ──────────────────────────────────────────────────────
class HomePage extends StatefulWidget {
  /// 登入頁面載入後傳入的資料
  final List<PlantItem>? initialPlants;
  final GoogleSignInAccount? googleUser;

  const HomePage({super.key, this.initialPlants, this.googleUser});

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  List<PlantItem> _plants = [];
  bool _isLoading = true;
  bool _needsApiKey = false;

  @override
  void initState() {
    super.initState();
    if (widget.initialPlants != null) {
      // 登入頁已載入完畢，直接使用傳入資料
      _plants = List.from(widget.initialPlants!);
      _isLoading = false;
      _sortPlants();
      _checkApiKey();
    } else {
      // 向下相容：直接從首頁啟動時自行載入
      _loadData();
    }
  }

  Future<void> _checkApiKey() async {
    final key = await StorageService.loadApiKey();
    if (mounted && (key == null || key.isEmpty)) {
      setState(() => _needsApiKey = true);
    }
  }

  Future<void> _loadData() async {
    try {
      final loadedFuture = StorageService.loadPlants();
      final modelFuture = GeminiService.initAndDetectModel();
      final keyFuture = StorageService.loadApiKey();
      final loaded = await loadedFuture;
      await modelFuture;
      final key = await keyFuture;
      setState(() {
        _plants = loaded;
        _isLoading = false;
        _needsApiKey = (key == null || key.isEmpty);
      });
      _sortPlants();
    } catch (e) {
      debugPrint('載入首頁資料時發生錯誤: $e');
      setState(() {
        _plants = [];
        _isLoading = false;
        _needsApiKey = true;
      });
    }
  }

  void _sortPlants() {
    _plants.sort((a, b) => b.lastUpdatedAt.compareTo(a.lastUpdatedAt));
  }

  // ── 新增植物 ───────────────────────────────────────────────
  Future<void> _showAddPlantDialog() async {
    final controller = TextEditingController();
    await showDialog(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => _AddPlantDialog(
        controller: controller,
        onConfirm: (flowerName) async {
          Navigator.pop(ctx);
          await _addPlant(flowerName);
        },
      ),
    );
  }

  Future<void> _addPlant(String flowerName) async {
    _showLoadingSnackBar('正在查詢「$flowerName」的培育資料...');
    try {
      final result = await GeminiService.initPlant(flowerName);
      final newPlant = PlantItem(
        id: 'plant_${DateTime.now().millisecondsSinceEpoch}',
        flowerName: flowerName,
        emoji: result.emoji,
        createdAt: DateTime.now(),
        basicInfo: result.info,
      );
      if (mounted) {
        ScaffoldMessenger.of(context).hideCurrentSnackBar();
        setState(() {
          _plants.add(newPlant);
          _sortPlants();
        });
        await StorageService.savePlants(_plants);
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).hideCurrentSnackBar();
        if (e.toString().contains('NOT_A_PLANT')) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('⚠️ 這個應該不是植物吧？'),
              backgroundColor: Color(0xFFD9534F),
              duration: Duration(seconds: 3),
            ),
          );
        } else {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text('⚠️ 發生錯誤: $e'),
              duration: const Duration(seconds: 3),
            ),
          );
        }
      }
    }
  }

  void _showLoadingSnackBar(String message) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Row(
          children: [
            const SizedBox(
              width: 18,
              height: 18,
              child: CircularProgressIndicator(
                strokeWidth: 2,
                color: Colors.white,
              ),
            ),
            const SizedBox(width: 12),
            Text(message),
          ],
        ),
        duration: const Duration(seconds: 30),
        backgroundColor: Colors.green.shade700,
      ),
    );
  }

  // ── 重命名 + 修改種植日期 ──────────────────────────────────
  Future<void> _showRenameDialog(PlantItem plant) async {
    final controller = TextEditingController(text: plant.customName);
    DateTime selectedDate = plant.createdAt;

    await showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
          title: Row(
            children: [
              Text(plant.emoji, style: const TextStyle(fontSize: 22)),
              const SizedBox(width: 8),
              const Text('修改資料'),
            ],
          ),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // 自訂名稱輸入框
              TextField(
                controller: controller,
                autofocus: true,
                decoration: InputDecoration(
                  labelText: '自訂名稱',
                  hintText: '輸入自訂名稱',
                  helperText: '花名：${plant.flowerName}',
                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
                  focusedBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                    borderSide: BorderSide(color: Colors.green.shade600, width: 2),
                  ),
                  filled: true,
                  fillColor: Colors.green.shade50,
                ),
              ),
              const SizedBox(height: 16),
              // 種植日期選擇
              Text(
                '種植日期',
                style: TextStyle(
                  fontSize: 12,
                  color: Colors.grey.shade600,
                  fontWeight: FontWeight.w500,
                ),
              ),
              const SizedBox(height: 6),
              InkWell(
                onTap: () async {
                  final picked = await showDatePicker(
                    context: ctx,
                    initialDate: selectedDate,
                    firstDate: DateTime(2000),
                    lastDate: DateTime.now(),
                    helpText: '選擇種植日期',
                    cancelText: '取消',
                    confirmText: '確定',
                    builder: (context, child) => Theme(
                      data: Theme.of(context).copyWith(
                        colorScheme: ColorScheme.light(
                          primary: Colors.green.shade700,
                          onPrimary: Colors.white,
                          surface: Colors.white,
                        ),
                      ),
                      child: child!,
                    ),
                  );
                  if (picked != null) {
                    setDialogState(() => selectedDate = picked);
                  }
                },
                borderRadius: BorderRadius.circular(12),
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                  decoration: BoxDecoration(
                    color: Colors.green.shade50,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: Colors.green.shade200),
                  ),
                  child: Row(
                    children: [
                      Icon(Icons.calendar_today_rounded,
                          size: 18, color: Colors.green.shade700),
                      const SizedBox(width: 10),
                      Text(
                        '${selectedDate.year}/${selectedDate.month.toString().padLeft(2, '0')}/${selectedDate.day.toString().padLeft(2, '0')}',
                        style: TextStyle(
                          fontSize: 15,
                          color: Colors.green.shade800,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const Spacer(),
                      Icon(Icons.edit_calendar_rounded,
                          size: 16, color: Colors.green.shade400),
                    ],
                  ),
                ),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: Text('取消', style: TextStyle(color: Colors.grey.shade600)),
            ),
            ElevatedButton(
              style: ElevatedButton.styleFrom(
                backgroundColor: Colors.green.shade600,
                foregroundColor: Colors.white,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(8),
                ),
              ),
              onPressed: () async {
                final name = controller.text.trim();
                final navigator = Navigator.of(ctx);
                if (name.isNotEmpty) {
                  setState(() {
                    plant.customName = name;
                    plant.createdAt = selectedDate;
                    plant.lastUpdatedAt = DateTime.now();
                  });
                  _sortPlants();
                  await StorageService.savePlants(_plants);
                }
                navigator.pop();
              },
              child: const Text('確定'),
            ),
          ],
        ),
      ),
    );
  }

  // ── 長按刪除 ───────────────────────────────────────────────
  Future<void> _showDeleteDialog(PlantItem plant) async {
    DeleteReason? selectedReason;

    await showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(20),
          ),
          backgroundColor: Colors.white,
          title: Row(
            children: [
              Text(plant.emoji, style: const TextStyle(fontSize: 24)),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  '刪除「${plant.customName}」？',
                  style: const TextStyle(
                    fontSize: 17,
                    fontWeight: FontWeight.bold,
                    color: Color(0xFF1B3B1A),
                  ),
                ),
              ),
            ],
          ),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                '請選擇刪除原因（必選）',
                style: TextStyle(
                  fontSize: 13,
                  color: Color(0xFF8DA38A),
                  fontWeight: FontWeight.w500,
                ),
              ),
              const SizedBox(height: 12),
              _reasonTile(
                ctx,
                setDialogState,
                emoji: '💀',
                label: '植物死掉了',
                value: DeleteReason.died,
                selected: selectedReason,
                onChanged: (v) => selectedReason = v,
              ),
              _reasonTile(
                ctx,
                setDialogState,
                emoji: '🔄',
                label: '重新整理植栽',
                value: DeleteReason.reorganized,
                selected: selectedReason,
                onChanged: (v) => selectedReason = v,
              ),
              _reasonTile(
                ctx,
                setDialogState,
                emoji: '🏷️',
                label: '我賣掉了',
                value: DeleteReason.sold,
                selected: selectedReason,
                onChanged: (v) => selectedReason = v,
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: Text('取消', style: TextStyle(color: Colors.grey.shade600)),
            ),
            ElevatedButton(
              style: ElevatedButton.styleFrom(
                backgroundColor: selectedReason != null
                    ? const Color(0xFFB85C5C)
                    : Colors.grey.shade300,
                foregroundColor: Colors.white,
                elevation: 0,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(10),
                ),
                padding: const EdgeInsets.symmetric(
                  horizontal: 20,
                  vertical: 12,
                ),
              ),
              onPressed: selectedReason == null
                  ? null
                  : () async {
                      plant.deleteReason = selectedReason;
                      Navigator.pop(ctx);
                      setState(() {
                        _plants.remove(plant);
                      });
                      await StorageService.savePlants(_plants);
                      if (!mounted) return;
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(
                          content: Text('已刪除「${plant.customName}」'),
                          backgroundColor: const Color(0xFF52796F),
                          behavior: SnackBarBehavior.floating,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12),
                          ),
                        ),
                      );
                    },
              child: const Text(
                '刪除',
                style: TextStyle(fontWeight: FontWeight.bold),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _reasonTile(
    BuildContext ctx,
    StateSetter setDialogState, {
    required String emoji,
    required String label,
    required DeleteReason value,
    required DeleteReason? selected,
    required void Function(DeleteReason?) onChanged,
  }) {
    final isSelected = selected == value;
    return GestureDetector(
      onTap: () => setDialogState(() => onChanged(value)),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        margin: const EdgeInsets.only(bottom: 8),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        decoration: BoxDecoration(
          color: isSelected
              ? const Color(0xFF2D4A22).withAlpha(18)
              : const Color(0xFFF9FAF9),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: isSelected
                ? const Color(0xFF2D4A22)
                : const Color(0xFFE0EBE0),
            width: isSelected ? 1.5 : 1,
          ),
        ),
        child: Row(
          children: [
            Text(emoji, style: const TextStyle(fontSize: 18)),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                label,
                style: TextStyle(
                  fontSize: 15,
                  fontWeight: isSelected ? FontWeight.w700 : FontWeight.w500,
                  color: isSelected
                      ? const Color(0xFF1B3B1A)
                      : const Color(0xFF3A5A38),
                ),
              ),
            ),
            if (isSelected)
              const Icon(
                Icons.check_circle_rounded,
                color: Color(0xFF2D4A22),
                size: 20,
              ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    // 若尚未設定 API Key，顯示引導畫面
    if (_needsApiKey) {
      return ApiKeySetupScreen(
        onKeyConfirmed: () => setState(() => _needsApiKey = false),
      );
    }

    return Scaffold(
      backgroundColor: const Color(0xFFF9FAF9),
      body: SafeArea(
        child: Stack(
          children: [
            // ── 層級 0：花園裝飾 ──
            if (!_isLoading && _plants.isNotEmpty)
              _GardenDecoration(plantCount: _plants.length),

            // ── 層級 1：主畫面內容 ──
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Padding(
                  padding: EdgeInsets.fromLTRB(24, 40, 24, 20),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '我的植物 🌱',
                        style: TextStyle(
                          fontSize: 32,
                          fontWeight: FontWeight.w800,
                          color: Color(0xFF1B3B1A),
                        ),
                      ),
                      SizedBox(height: 8),
                      Text(
                        '長按日誌可刪除　點擊開始對話',
                        style: TextStyle(fontSize: 14, color: Color(0xFF8DA38A)),
                      ),
                    ],
                  ),
                ),
                Expanded(
                  child: _isLoading
                      ? const Center(
                          child: CircularProgressIndicator(
                            color: Color(0xFF2D4A22),
                          ),
                        )
                      : _plants.isEmpty
                      ? _buildEmpty()
                      : _buildList(),
                ),
              ],
            ),

            // ── 層級 2：右上角—AI 模型標籤 + 頭像按鈕 ──
            Positioned(
              top: 14,
              right: 14,
              child: Row(
                children: [
                  // AI 模型標籤
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                    decoration: BoxDecoration(
                      gradient: const LinearGradient(
                        colors: [Color(0xFF2D4A22), Color(0xFF3F6632)],
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                      ),
                      borderRadius: BorderRadius.circular(20),
                      boxShadow: [
                        BoxShadow(
                          color: const Color(0xFF2D4A22).withAlpha(64),
                          blurRadius: 8,
                          offset: const Offset(0, 3),
                        ),
                      ],
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(Icons.auto_awesome, size: 14,
                            color: Color(0xFFFFD700)),
                        const SizedBox(width: 6),
                        Text(
                          'AI: ${GeminiService.currentModel}',
                          style: const TextStyle(
                            fontSize: 12,
                            color: Colors.white,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 10),
                  // Google 頭像按鈕
                  GestureDetector(
                    onTap: _showProfileSheet,
                    child: _buildAvatar(),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
      floatingActionButton: BouncyTap(
        onTap: _showAddPlantDialog,
        child: FloatingActionButton.extended(
          onPressed: null,
          backgroundColor: const Color(0xFF2D4A22),
          foregroundColor: Colors.white,
          elevation: 4,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(20),
          ),
          icon: const Icon(Icons.add),
          label: const Text(
            '新增植物',
            style: TextStyle(fontWeight: FontWeight.w600),
          ),
        ),
      ),
    );
  }

  // ── 頭像 Widget ────────────────────────────────────
  Widget _buildAvatar() {
    final photoUrl = widget.googleUser?.photoUrl;
    return Container(
      width: 38,
      height: 38,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        border: Border.all(color: Colors.white, width: 2),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withAlpha(40),
            blurRadius: 6,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: ClipOval(
        child: photoUrl != null
            ? Image.network(
                photoUrl,
                fit: BoxFit.cover,
                errorBuilder: (_, e, s) => _defaultAvatar(),
              )
            : _defaultAvatar(),
      ),
    );
  }

  Widget _defaultAvatar() {
    return Container(
      color: const Color(0xFF2D4A22),
      alignment: Alignment.center,
      child: const Icon(Icons.person_rounded, color: Colors.white, size: 22),
    );
  }

  // ── 個人設定 BottomSheet ─────────────────────────────
  void _showProfileSheet() {
    final user = widget.googleUser;
    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (ctx) => Container(
        decoration: const BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
        ),
        padding: const EdgeInsets.fromLTRB(24, 20, 24, 32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            // 拖洿把手
            Container(
              width: 40,
              height: 4,
              margin: const EdgeInsets.only(bottom: 20),
              decoration: BoxDecoration(
                color: Colors.grey.shade300,
                borderRadius: BorderRadius.circular(4),
              ),
            ),
            // 頭像 + 名稱
            Row(
              children: [
                _buildAvatar(),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        user?.displayName ?? '我的帳號',
                        style: const TextStyle(
                          fontSize: 17,
                          fontWeight: FontWeight.w700,
                          color: Color(0xFF1B3B1A),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 24),
            const Divider(height: 1),
            const SizedBox(height: 12),
            // 立即同步
            _profileTile(
              icon: Icons.cloud_sync_rounded,
              label: '立即同步至雲端',
              color: const Color(0xFF2D4A22),
              onTap: () async {
                Navigator.pop(ctx);
                await _manualSync();
              },
            ),
            // 登出
            _profileTile(
              icon: Icons.logout_rounded,
              label: '登出 Google 帳號',
              color: const Color(0xFF52796F),
              onTap: () async {
                Navigator.pop(ctx);
                await _signOut();
              },
            ),
            // 清除雲端備份
            _profileTile(
              icon: Icons.delete_forever_rounded,
              label: '清除雲端備份資料',
              color: const Color(0xFFB85C5C),
              onTap: () {
                Navigator.pop(ctx);
                _confirmDeleteCloud();
              },
            ),
          ],
        ),
      ),
    );
  }

  Widget _profileTile({
    required IconData icon,
    required String label,
    required Color color,
    required VoidCallback onTap,
  }) {
    return ListTile(
      contentPadding: EdgeInsets.zero,
      leading: Container(
        width: 40,
        height: 40,
        decoration: BoxDecoration(
          color: color.withAlpha(20),
          borderRadius: BorderRadius.circular(12),
        ),
        child: Icon(icon, color: color, size: 22),
      ),
      title: Text(
        label,
        style: TextStyle(
          fontSize: 15,
          fontWeight: FontWeight.w600,
          color: color,
        ),
      ),
      trailing: Icon(Icons.chevron_right, color: color.withAlpha(120)),
      onTap: onTap,
    );
  }

  Future<void> _manualSync() async {
    _showLoadingSnackBar('正在同步資料至雲端...');
    try {
      final prefs = await SharedPreferences.getInstance();
      final plantsJson = prefs.getString('plants_data') ?? '[]';
      final apiKey = await StorageService.loadApiKey() ?? '';
      final backup = jsonEncode({
        'plants': plantsJson,
        'gemini_api_key': apiKey,
        'backup_at': DateTime.now().toIso8601String(),
      });
      final success = await GoogleService.backupToCloud(backup);
      if (mounted) {
        ScaffoldMessenger.of(context).hideCurrentSnackBar();
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(success ? '✅ 雲端同步成功！' : '⚠️ 同步失敗，請稍後再試'),
          backgroundColor: success ? const Color(0xFF52796F) : const Color(0xFFB85C5C),
          behavior: SnackBarBehavior.floating,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        ));
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).hideCurrentSnackBar();
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('⚠️ 同步失敗，請確認網路連線'),
          backgroundColor: Color(0xFFB85C5C),
        ));
      }
    }
  }

  Future<void> _signOut() async {
    await GoogleService.signOut();
    await StorageService.clearApiKey();
    if (!mounted) return;
    Navigator.of(context).pushAndRemoveUntil(
      MaterialPageRoute(
        builder: (_) => LoginScreen(
          onLogin: (ctx, plants, user) => Navigator.of(ctx).pushReplacement(
            MaterialPageRoute(
              builder: (_) => HomePage(initialPlants: plants, googleUser: user),
            ),
          ),
        ),
      ),
      (route) => false,
    );
  }

  Future<void> _confirmDeleteCloud() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: const Row(
          children: [
            Text('🚨', style: TextStyle(fontSize: 24)),
            SizedBox(width: 8),
            Text('確認刪除雲端資料'),
          ],
        ),
        content: const Text(
          '此動作將永久刪除您備份在 Google 雲端的所有植物日記與金鑰資料。'
          '本機的資料不會受影響。此動作無法還原。',
          style: TextStyle(height: 1.6),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text('取消',
                style: TextStyle(color: Colors.grey.shade600)),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: const Color(0xFFB85C5C),
              foregroundColor: Colors.white,
              shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(10)),
            ),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('確認刪除',
                style: TextStyle(fontWeight: FontWeight.bold)),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    _showLoadingSnackBar('正在刪除雲端資料...');
    final success = await GoogleService.deleteCloudBackup();
    if (!mounted) return;
    ScaffoldMessenger.of(context).hideCurrentSnackBar();
    if (success) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text('✅ 雲端備份已完全刪除。即將登出...'),
        backgroundColor: Color(0xFF52796F),
        behavior: SnackBarBehavior.floating,
      ));
      await Future.delayed(const Duration(seconds: 2));
      await _signOut();
    } else {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text('⚠️ 刪除失敗，請確認網路連線'),
        backgroundColor: Color(0xFFB85C5C),
      ));
    }
  }


  Widget _buildEmpty() {
    return Center(
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          const _FloatingPlant(
            child: Text('🪴', style: TextStyle(fontSize: 72)),
          ),
          const SizedBox(height: 16),
          const Text(
            '還沒有任何植物',
            style: TextStyle(
              fontSize: 20,
              color: Color(0xFF1B3B1A),
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            '點右下角新增第一盆植物！',
            style: TextStyle(fontSize: 14, color: Color(0xFF8DA38A)),
          ),
        ],
      ),
    );
  }

  Widget _buildList() {
    return ListView.builder(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 100),
      itemCount: _plants.length,
      itemBuilder: (_, i) => _buildCard(_plants[i], i),
    );
  }

  Widget _buildCard(PlantItem plant, int index) {
    return TweenAnimationBuilder<double>(
      tween: Tween<double>(begin: 0.0, end: 1.0),
      duration: Duration(milliseconds: 350 + (index * 60).clamp(0, 350)),
      curve: Curves.easeOutCubic,
      builder: (context, value, child) {
        return Transform.translate(
          offset: Offset(0, 20 * (1.0 - value)),
          child: Opacity(opacity: value, child: child),
        );
      },
      child: BouncyTap(
        onTap: () async {
          await Navigator.push(
            context,
            MaterialPageRoute(
              builder: (_) =>
                  PlantDetailScreen(plant: plant, allPlants: _plants),
            ),
          );
          setState(_sortPlants);
        },
        onLongPress: () => _showDeleteDialog(plant),
        child: Container(
          margin: const EdgeInsets.only(bottom: 16),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(24),
            boxShadow: [
              BoxShadow(
                color: const Color(0xFF2D4A22).withAlpha(15),
                blurRadius: 20,
                offset: const Offset(0, 8),
              ),
            ],
          ),
          child: Padding(
            padding: const EdgeInsets.all(20),
            child: Row(
              children: [
                // Emoji 圓形圖示
                Container(
                  width: 64,
                  height: 64,
                  decoration: const BoxDecoration(
                    gradient: LinearGradient(
                      colors: [Color(0xFFE8F0E6), Color(0xFFD4E2D2)],
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                    ),
                    shape: BoxShape.circle,
                  ),
                  alignment: Alignment.center,
                  child: Text(
                    plant.emoji,
                    style: const TextStyle(fontSize: 32),
                  ),
                ),
                const SizedBox(width: 16),
                // 文字區
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Row(
                              children: [
                                Flexible(
                                  child: Text(
                                    plant.customName,
                                    style: const TextStyle(
                                      fontSize: 18,
                                      fontWeight: FontWeight.bold,
                                      color: Color(0xFF1B3B1A),
                                    ),
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                                const SizedBox(width: 8),
                                _buildHealthBadge(plant),
                              ],
                            ),
                          ),
                          // 重命名按鈕
                          GestureDetector(
                            onTap: () => _showRenameDialog(plant),
                            child: const Icon(
                              Icons.edit_outlined,
                              size: 18,
                              color: Color(0xFF8DA38A),
                            ),
                          ),
                        ],
                      ),
                      if (plant.customName != plant.flowerName) ...[
                        const SizedBox(height: 2),
                        Text(
                          plant.flowerName,
                          style: const TextStyle(
                            fontSize: 12,
                            color: Color(0xFF8DA38A),
                          ),
                        ),
                      ],
                      const SizedBox(height: 8),
                      Row(
                        children: [
                          _infoChip(
                            Icons.eco_outlined,
                            '種植 ${_fmtDate(plant.createdAt)}',
                            const Color(0xFF52796F),
                          ),
                          const SizedBox(width: 10),
                          _infoChip(
                            Icons.update,
                            '更新 ${_fmtRelative(plant.lastUpdatedAt)}',
                            const Color(0xFF8DA38A),
                          ),
                        ],
                      ),
                      if (plant.chatMessages.isNotEmpty) ...[
                        const SizedBox(height: 6),
                        Row(
                          children: [
                            const Icon(
                              Icons.chat_bubble_outline,
                              size: 13,
                              color: Color(0xFF52796F),
                            ),
                            const SizedBox(width: 4),
                            Text(
                              '${plant.chatMessages.length} 則對話',
                              style: const TextStyle(
                                fontSize: 12,
                                color: Color(0xFF52796F),
                              ),
                            ),
                            if (plant.photoHistory.isNotEmpty) ...[
                              const SizedBox(width: 10),
                              const Icon(
                                Icons.photo_library_outlined,
                                size: 13,
                                color: Color(0xFF8DA38A),
                              ),
                              const SizedBox(width: 4),
                              Text(
                                '${plant.photoHistory.length} 張照片',
                                style: const TextStyle(
                                  fontSize: 12,
                                  color: Color(0xFF8DA38A),
                                ),
                              ),
                            ],
                          ],
                        ),
                      ],
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                const Icon(Icons.chevron_right, color: Color(0xFFD4E2D2)),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildHealthBadge(PlantItem plant) {
    Color bgColor;
    Color textColor;
    String text;

    switch (plant.healthStatus) {
      case HealthStatus.good:
        bgColor = const Color(0xFFE8F0E6);
        textColor = const Color(0xFF2D4A22);
        text = '🟢 健康';
        break;
      case HealthStatus.warning:
        bgColor = const Color(0xFFFFF7E6);
        textColor = const Color(0xFFB87800);
        text = '🟡 注意';
        break;
      case HealthStatus.danger:
        bgColor = const Color(0xFFFFEBEE);
        textColor = const Color(0xFFB85C5C);
        text = '🔴 危險';
        break;
      case HealthStatus.unknown:
        bgColor = const Color(0xFFF0F0F0);
        textColor = const Color(0xFF888888);
        text = '⚪ 標記狀態';
        break;
    }

    return GestureDetector(
      onTap: () => _showHealthStatusDialog(plant),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
        decoration: BoxDecoration(
          color: bgColor,
          borderRadius: BorderRadius.circular(8),
        ),
        child: Text(
          text,
          style: TextStyle(
            fontSize: 10,
            fontWeight: FontWeight.w600,
            color: textColor,
          ),
        ),
      ),
    );
  }

  void _showHealthStatusDialog(PlantItem plant) {
    showModalBottomSheet(
      context: context,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (context) {
        return Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text(
                '設定植物狀態',
                style: TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.bold,
                  color: Color(0xFF1B3B1A),
                ),
              ),
              const SizedBox(height: 16),
              _buildStatusOption(
                plant,
                HealthStatus.good,
                '🟢',
                '健康',
                '植物生長狀況良好',
                const Color(0xFFE8F0E6),
                const Color(0xFF2D4A22),
              ),
              const SizedBox(height: 8),
              _buildStatusOption(
                plant,
                HealthStatus.warning,
                '🟡',
                '注意',
                '需要多加關注，如稍微枯黃',
                const Color(0xFFFFF7E6),
                const Color(0xFFB87800),
              ),
              const SizedBox(height: 8),
              _buildStatusOption(
                plant,
                HealthStatus.danger,
                '🔴',
                '危險',
                '植物狀況不佳，急需救援',
                const Color(0xFFFFEBEE),
                const Color(0xFFB85C5C),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildStatusOption(
    PlantItem plant,
    HealthStatus status,
    String emoji,
    String title,
    String subtitle,
    Color bgColor,
    Color textColor,
  ) {
    final isSelected = plant.healthStatus == status;
    return InkWell(
      onTap: () async {
        setState(() {
          plant.healthStatus = status;
        });
        await StorageService.savePlants(_plants); // 修改狀態後儲存
        if (mounted) Navigator.pop(context);
      },
      borderRadius: BorderRadius.circular(16),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        decoration: BoxDecoration(
          color: isSelected ? bgColor : Colors.transparent,
          border: Border.all(
            color: isSelected ? textColor : const Color(0xFFEAEAEA),
            width: isSelected ? 2 : 1,
          ),
          borderRadius: BorderRadius.circular(16),
        ),
        child: Row(
          children: [
            Text(emoji, style: const TextStyle(fontSize: 24)),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.bold,
                      color: isSelected ? textColor : const Color(0xFF2D3A2E),
                    ),
                  ),
                  Text(
                    subtitle,
                    style: TextStyle(
                      fontSize: 12,
                      color: isSelected
                          ? textColor.withAlpha(200)
                          : const Color(0xFF8DA38A),
                    ),
                  ),
                ],
              ),
            ),
            if (isSelected) Icon(Icons.check_circle, color: textColor),
          ],
        ),
      ),
    );
  }

  Widget _infoChip(IconData icon, String label, Color color) {
    return Row(
      children: [
        Icon(icon, size: 12, color: color),
        const SizedBox(width: 3),
        Text(
          label,
          style: TextStyle(
            fontSize: 11,
            color: color,
            fontWeight: FontWeight.w500,
          ),
        ),
      ],
    );
  }

  String _fmtDate(DateTime dt) =>
      '${dt.year}/${dt.month.toString().padLeft(2, '0')}/${dt.day.toString().padLeft(2, '0')}';

  String _fmtRelative(DateTime dt) {
    final diff = DateTime.now().difference(dt);
    if (diff.inMinutes < 60) return '${diff.inMinutes} 分鐘前';
    if (diff.inHours < 24) return '${diff.inHours} 小時前';
    if (diff.inDays < 7) return '${diff.inDays} 天前';
    return _fmtDate(dt);
  }
}

// ─── 新增植物 Dialog ────────────────────────────────────────────
class _AddPlantDialog extends StatefulWidget {
  final TextEditingController controller;
  final Future<void> Function(String) onConfirm;

  const _AddPlantDialog({required this.controller, required this.onConfirm});

  @override
  State<_AddPlantDialog> createState() => _AddPlantDialogState();
}

class _AddPlantDialogState extends State<_AddPlantDialog> {
  bool _loading = false;
  String _loadingMessage = 'Gemini 正在查詢培育資料...';

  Future<void> _pickAndIdentifyImage() async {
    final picker = ImagePicker();
    final pickedFile = await picker.pickImage(
      source: ImageSource.gallery,
      maxWidth: 800,
    );

    if (pickedFile != null) {
      final bytes = await pickedFile.readAsBytes();
      if (!mounted) return;
      setState(() {
        _loading = true;
        _loadingMessage = '正在辨識植物照片...';
      });

      // 自動偵測圖片的真實 MIME type（解決 Windows 平台辨識失敗問題）
      // PNG magic bytes: 0x89 0x50 0x4E 0x47
      // JPEG magic bytes: 0xFF 0xD8
      // GIF magic bytes: 0x47 0x49 0x46
      // WebP: 0x52 0x49 0x46 0x46 + offset 0x57 0x45 0x42 0x50
      String mimeType = 'image/jpeg'; // 預設
      if (bytes.length >= 4) {
        if (bytes[0] == 0x89 && bytes[1] == 0x50 &&
            bytes[2] == 0x4E && bytes[3] == 0x47) {
          mimeType = 'image/png';
        } else if (bytes[0] == 0x47 && bytes[1] == 0x49 && bytes[2] == 0x46) {
          mimeType = 'image/gif';
        } else if (bytes.length >= 12 &&
            bytes[0] == 0x52 && bytes[1] == 0x49 &&
            bytes[2] == 0x46 && bytes[3] == 0x46 &&
            bytes[8] == 0x57 && bytes[9] == 0x45 &&
            bytes[10] == 0x42 && bytes[11] == 0x50) {
          mimeType = 'image/webp';
        }
      }
      debugPrint('📷 圖片 MIME type 偵測結果: $mimeType（圖片大小: ${bytes.length} bytes）');

      final identifiedName = await GeminiService.identifyPlant(bytes, mimeType: mimeType);

      if (identifiedName == '無法辨識') {
        if (!mounted) return;
        setState(() {
          _loading = false;
          _loadingMessage = 'Gemini 正在查詢培育資料...';
        });
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('⚠️ AI 無法辨識照片中的植物，請手動輸入。')),
        );
      } else {
        await widget.onConfirm(identifiedName);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
      backgroundColor: Colors.white,
      title: const Row(
        children: [
          Text('🌱', style: TextStyle(fontSize: 24)),
          SizedBox(width: 8),
          Text(
            '新增植物',
            style: TextStyle(
              fontWeight: FontWeight.bold,
              color: Color(0xFF1B3B1A),
            ),
          ),
        ],
      ),
      content: _loading
          ? SizedBox(
              height: 100,
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  const CircularProgressIndicator(color: Color(0xFF2D4A22)),
                  const SizedBox(height: 16),
                  Text(
                    _loadingMessage,
                    style: const TextStyle(color: Color(0xFF52796F)),
                  ),
                ],
              ),
            )
          : Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: widget.controller,
                  autofocus: true,
                  decoration: InputDecoration(
                    hintText: '輸入花名（例：玫瑰、薰衣草）',
                    hintStyle: const TextStyle(
                      color: Color(0xFFA5B8A3),
                      fontSize: 14,
                    ),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(16),
                      borderSide: BorderSide.none,
                    ),
                    focusedBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(16),
                      borderSide: const BorderSide(
                        color: Color(0xFF52796F),
                        width: 1.5,
                      ),
                    ),
                    filled: true,
                    fillColor: const Color(0xFFF9FAF9),
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 14,
                    ),
                  ),
                ),
                const SizedBox(height: 16),
                SizedBox(
                  width: double.infinity,
                  child: OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(
                      foregroundColor: const Color(0xFF2D4A22),
                      side: const BorderSide(color: Color(0xFFD4E2D2)),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                      padding: const EdgeInsets.symmetric(vertical: 12),
                    ),
                    onPressed: _pickAndIdentifyImage,
                    icon: const Icon(Icons.photo_camera_rounded, size: 20),
                    label: const Text('不清楚名字？拍照辨識'),
                  ),
                ),
              ],
            ),
      actions: _loading
          ? []
          : [
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: const Text(
                  '取消',
                  style: TextStyle(color: Color(0xFF8DA38A)),
                ),
              ),
              ElevatedButton(
                style: ElevatedButton.styleFrom(
                  backgroundColor: const Color(0xFF2D4A22),
                  foregroundColor: Colors.white,
                  elevation: 0,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 24,
                    vertical: 12,
                  ),
                ),
                onPressed: () async {
                  final name = widget.controller.text.trim();
                  if (name.isEmpty) return;
                  setState(() {
                    _loading = true;
                    _loadingMessage = 'Gemini 正在查詢培育資料...';
                  });
                  await widget.onConfirm(name);
                },
                child: const Text(
                  '確定新增',
                  style: TextStyle(fontWeight: FontWeight.bold),
                ),
              ),
            ],
    );
  }
}

class BouncyTap extends StatefulWidget {
  final Widget child;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  const BouncyTap({
    super.key,
    required this.child,
    this.onTap,
    this.onLongPress,
  });

  @override
  State<BouncyTap> createState() => _BouncyTapState();
}

class _BouncyTapState extends State<BouncyTap>
    with SingleTickerProviderStateMixin {
  late AnimationController _controller;
  late Animation<double> _scale;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 100),
    );
    _scale = Tween<double>(
      begin: 1.0,
      end: 0.96,
    ).animate(CurvedAnimation(parent: _controller, curve: Curves.easeOut));
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final enabled = widget.onTap != null || widget.onLongPress != null;
    if (!enabled) return widget.child;

    return GestureDetector(
      onTapDown: (_) => _controller.forward(),
      onTapUp: (_) {
        _controller.reverse();
        if (widget.onTap != null) {
          widget.onTap!();
        }
      },
      onTapCancel: () => _controller.reverse(),
      onLongPress: widget.onLongPress != null
          ? () {
              _controller.reverse();
              widget.onLongPress!();
            }
          : null,
      child: ScaleTransition(scale: _scale, child: widget.child),
    );
  }
}

class _FloatingPlant extends StatefulWidget {
  final Widget child;
  const _FloatingPlant({required this.child});

  @override
  State<_FloatingPlant> createState() => _FloatingPlantState();
}

class _FloatingPlantState extends State<_FloatingPlant>
    with SingleTickerProviderStateMixin {
  late AnimationController _controller;
  late Animation<double> _animation;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 2),
    );
    _animation = Tween<double>(begin: 0.0, end: -12.0).animate(
      CurvedAnimation(parent: _controller, curve: Curves.easeInOutSine),
    );
    _controller.repeat(reverse: true);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _animation,
      builder: (context, child) {
        return Transform.translate(
          offset: Offset(0, _animation.value),
          child: child,
        );
      },
      child: widget.child,
    );
  }
}

// ══════════════════════════════════════════════════════════════════
// 花園裝飾系統（依植物數量分 4 等級顯示背景小花微動畫）
// ══════════════════════════════════════════════════════════════════

/// 單朵花的定位與動畫參數
class _FlowerDeco {
  final String emoji;
  final double? left;
  final double? right;
  final double? top;
  final double? bottom;
  final double size;
  final int    durMs;   // 飄浮週期（毫秒）
  final double amp;     // 飄浮振幅（px）

  const _FlowerDeco({
    required this.emoji,
    this.left,
    this.right,
    this.top,
    this.bottom,
    required this.size,
    required this.durMs,
    required this.amp,
  });
}

/// 依植物數量渲染不同密度的背景花朵裝飾（IgnorePointer，不影響互動）
class _GardenDecoration extends StatelessWidget {
  final int plantCount;
  const _GardenDecoration({required this.plantCount});

  // Lv.1: 1 盆以上，右下角 2 朵
  static const _lv1 = [
    _FlowerDeco(emoji: '🌸', right: 18, bottom: 118, size: 28, durMs: 2200, amp: 7),
    _FlowerDeco(emoji: '🌿', right: 52, bottom: 84,  size: 22, durMs: 2600, amp: 6),
  ];

  // Lv.2: 3 盆以上，左右下角共 5 朵
  static const _lv2 = [
    _FlowerDeco(emoji: '🌸', right: 18, bottom: 120, size: 30, durMs: 2200, amp: 8),
    _FlowerDeco(emoji: '🌺', right: 55, bottom: 88,  size: 24, durMs: 2700, amp: 7),
    _FlowerDeco(emoji: '🍃', right: 24, bottom: 156, size: 20, durMs: 2400, amp: 6),
    _FlowerDeco(emoji: '🌼', left:  18, bottom: 112, size: 26, durMs: 2500, amp: 7),
    _FlowerDeco(emoji: '🌿', left:  52, bottom: 82,  size: 22, durMs: 2800, amp: 6),
  ];

  // Lv.3: 6 盆以上，三個角落共 8 朵
  static const _lv3 = [
    _FlowerDeco(emoji: '🌸', right: 18, bottom: 120, size: 32, durMs: 2200, amp: 8),
    _FlowerDeco(emoji: '🌺', right: 57, bottom: 86,  size: 26, durMs: 2700, amp: 7),
    _FlowerDeco(emoji: '🍃', right: 24, bottom: 158, size: 20, durMs: 2400, amp: 6),
    _FlowerDeco(emoji: '🌼', left:  18, bottom: 114, size: 28, durMs: 2500, amp: 8),
    _FlowerDeco(emoji: '🌿', left:  54, bottom: 84,  size: 22, durMs: 2800, amp: 6),
    _FlowerDeco(emoji: '🌷', right: 20, bottom: 302, size: 26, durMs: 2300, amp: 9),
    _FlowerDeco(emoji: '🌻', right: 60, bottom: 272, size: 24, durMs: 2600, amp: 7),
    _FlowerDeco(emoji: '🌱', left:  22, bottom: 292, size: 22, durMs: 2900, amp: 7),
  ];

  // Lv.4: 10 盆以上，四個角落共 12 朵，形成花園感
  static const _lv4 = [
    _FlowerDeco(emoji: '🌸', right: 18, bottom: 120, size: 34, durMs: 2200, amp: 9),
    _FlowerDeco(emoji: '🌺', right: 60, bottom: 84,  size: 28, durMs: 2700, amp: 8),
    _FlowerDeco(emoji: '🍃', right: 26, bottom: 160, size: 22, durMs: 2400, amp: 6),
    _FlowerDeco(emoji: '🌼', left:  18, bottom: 114, size: 30, durMs: 2500, amp: 8),
    _FlowerDeco(emoji: '🌿', left:  56, bottom: 84,  size: 24, durMs: 2800, amp: 7),
    _FlowerDeco(emoji: '🌷', right: 20, bottom: 304, size: 28, durMs: 2300, amp: 9),
    _FlowerDeco(emoji: '🌻', right: 64, bottom: 270, size: 26, durMs: 2600, amp: 8),
    _FlowerDeco(emoji: '🌱', left:  22, bottom: 294, size: 22, durMs: 2900, amp: 7),
    _FlowerDeco(emoji: '🪷', left:  60, bottom: 268, size: 26, durMs: 2100, amp: 8),
    _FlowerDeco(emoji: '💐', left:  20, bottom: 322, size: 24, durMs: 2400, amp: 7),
    _FlowerDeco(emoji: '🌸', right: 22, top:    142, size: 22, durMs: 2600, amp: 7),
    _FlowerDeco(emoji: '🌺', left:  22, top:    152, size: 24, durMs: 2800, amp: 8),
  ];

  List<_FlowerDeco> get _flowers {
    if (plantCount >= 10) return _lv4;
    if (plantCount >= 6)  return _lv3;
    if (plantCount >= 3)  return _lv2;
    return _lv1;
  }

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      child: Stack(
        children: _flowers
            .map((f) => Positioned(
                  left:   f.left,
                  right:  f.right,
                  top:    f.top,
                  bottom: f.bottom,
                  child:  _FloatingFlowerDeco(flower: f),
                ))
            .toList(),
      ),
    );
  }
}

/// 單朵有飄浮動畫的背景裝飾花
class _FloatingFlowerDeco extends StatefulWidget {
  final _FlowerDeco flower;
  const _FloatingFlowerDeco({required this.flower});

  @override
  State<_FloatingFlowerDeco> createState() => _FloatingFlowerDecoState();
}

class _FloatingFlowerDecoState extends State<_FloatingFlowerDeco>
    with SingleTickerProviderStateMixin {
  late AnimationController _ctrl;
  late Animation<double>   _anim;

  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(
      vsync: this,
      duration: Duration(milliseconds: widget.flower.durMs),
    );
    _anim = Tween<double>(begin: 0, end: -widget.flower.amp).animate(
      CurvedAnimation(parent: _ctrl, curve: Curves.easeInOutSine),
    );
    // 用週期時長做隨機偏移，讓每朵花不同步
    final delayMs = (widget.flower.durMs * 0.38).round();
    Future.delayed(Duration(milliseconds: delayMs), () {
      if (mounted) _ctrl.repeat(reverse: true);
    });
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _anim,
      builder: (context, _) => Transform.translate(
        offset: Offset(0, _anim.value),
        child: Opacity(
          opacity: 0.72,
          child: Text(
            widget.flower.emoji,
            style: TextStyle(fontSize: widget.flower.size),
          ),
        ),
      ),
    );
  }
}
