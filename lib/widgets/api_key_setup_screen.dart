import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';
import '../services/gemini_service.dart';
import '../services/storage_service.dart';
import '../services/google_service.dart';

/// API 金鑰設定引導全螢幕畫面（三步驟：說明 → 前往 AI Studio → 貼上驗證）
class ApiKeySetupScreen extends StatefulWidget {
  /// 設定成功後的回呼
  final VoidCallback onKeyConfirmed;

  const ApiKeySetupScreen({super.key, required this.onKeyConfirmed});

  @override
  State<ApiKeySetupScreen> createState() => _ApiKeySetupScreenState();
}

class _ApiKeySetupScreenState extends State<ApiKeySetupScreen> {
  final _controller = TextEditingController();
  bool _isValidating = false;
  String? _errorMessage;

  static const String _aiStudioUrl = 'https://aistudio.google.com/app/apikey';

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _openAiStudio() async {
    final uri = Uri.parse(_aiStudioUrl);
    if (await canLaunchUrl(uri)) {
      await launchUrl(uri, mode: LaunchMode.externalApplication);
    }
  }

  Future<void> _validateAndSave() async {
    final key = _controller.text.trim();
    if (key.isEmpty) {
      setState(() => _errorMessage = '請先貼上您的 API 金鑰');
      return;
    }

    setState(() {
      _isValidating = true;
      _errorMessage = null;
    });

    final isValid = await GeminiService.validateApiKey(key);

    if (!mounted) return;

    if (isValid) {
      // 1. 儲存金鑰至本機
      await StorageService.saveApiKey(key);

      // 2. 同步備份至 Google Drive（植物資料 + 金鑰）
      try {
        final plantsJson = await _buildBackupJson(key);
        await GoogleService.backupToCloud(plantsJson);
      } catch (e) {
        debugPrint('金鑰驗證成功但雲端備份失敗（不影響繼續使用）: $e');
      }

      if (mounted) {
        setState(() => _isValidating = false);
        widget.onKeyConfirmed();
      }
    } else {
      setState(() {
        _isValidating = false;
        _errorMessage = '金鑰驗證失敗，請確認是否完整複製，或重新前往 AI Studio 取得新金鑰。';
      });
    }
  }

  /// 建立備份 JSON（包含目前的植物資料和金鑰）
  Future<String> _buildBackupJson(String apiKey) async {
    final prefs = await SharedPreferences.getInstance();
    final plantsJson = prefs.getString('plants_data') ?? '[]';
    return jsonEncode({
      'plants': plantsJson,
      'gemini_api_key': apiKey,
      'backup_at': DateTime.now().toIso8601String(),
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFFF9FAF9),
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(28, 48, 28, 32),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // ── 標題區 ──────────────────────────────────────
              const Text('🌱', style: TextStyle(fontSize: 48)),
              const SizedBox(height: 16),
              Text(
                '設定您的個人 AI 助理',
                style: GoogleFonts.notoSansTc(
                  fontSize: 26,
                  fontWeight: FontWeight.w800,
                  color: const Color(0xFF1B3B1A),
                ),
              ),
              const SizedBox(height: 6),
              Text(
                '只需設定一次，之後換裝置也會自動帶入 ✨',
                style: TextStyle(fontSize: 13, color: Colors.grey.shade600),
              ),
              const SizedBox(height: 20),
              // 安全說明卡片
              Container(
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: const Color(0xFFE8F0E6),
                  borderRadius: BorderRadius.circular(16),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _infoRow('🔒', '金鑰只存在您自己的裝置與 Google 雲端，我們無法得知'),
                    const SizedBox(height: 8),
                    _infoRow('🎁', '這是 Google 官方提供給個人的完全免費額度，不需綁定信用卡'),
                    const SizedBox(height: 8),
                    _infoRow('⚡', '免費額度用完只會暫停回應，絕對不會產生任何費用'),
                  ],
                ),
              ),

              const SizedBox(height: 32),

              // ── 步驟一：前往取得金鑰 ─────────────────────
              _stepLabel('1', '前往 Google 取得免費金鑰'),
              const SizedBox(height: 8),
              Text(
                '點擊下方按鈕開啟 Google AI Studio，登入後點擊「Create API key」即可複製您的金鑰。',
                style: TextStyle(fontSize: 14, color: Colors.grey.shade600, height: 1.6),
              ),
              const SizedBox(height: 12),
              SizedBox(
                width: double.infinity,
                child: OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(
                    foregroundColor: const Color(0xFF2D4A22),
                    side: const BorderSide(color: Color(0xFF2D4A22), width: 1.5),
                    padding: const EdgeInsets.symmetric(vertical: 14),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                    ),
                  ),
                  onPressed: _openAiStudio,
                  icon: const Icon(Icons.open_in_new_rounded, size: 20),
                  label: const Text(
                    '前往 Google AI Studio 取得免費金鑰',
                    style: TextStyle(fontWeight: FontWeight.w600, fontSize: 14),
                  ),
                ),
              ),

              const SizedBox(height: 28),

              // ── 步驟二：貼上金鑰 ─────────────────────────
              _stepLabel('2', '將金鑰貼入下方欄位'),
              const SizedBox(height: 10),
              TextField(
                controller: _controller,
                obscureText: true,
                onChanged: (_) => setState(() => _errorMessage = null),
                decoration: InputDecoration(
                  hintText: '貼上您的 API 金鑰（AIzaSy...）',
                  hintStyle: TextStyle(color: Colors.grey.shade400, fontSize: 14),
                  errorText: _errorMessage,
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(14),
                    borderSide: const BorderSide(color: Color(0xFFD4E2D2)),
                  ),
                  focusedBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(14),
                    borderSide: const BorderSide(color: Color(0xFF2D4A22), width: 2),
                  ),
                  filled: true,
                  fillColor: Colors.white,
                  contentPadding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 14,
                  ),
                  suffixIcon: IconButton(
                    icon: const Icon(Icons.clear, size: 18),
                    onPressed: () => _controller.clear(),
                    color: Colors.grey.shade400,
                  ),
                ),
              ),

              const SizedBox(height: 24),

              // ── 步驟三：驗證並儲存 ───────────────────────
              _stepLabel('3', '驗證並開始使用'),
              const SizedBox(height: 10),
              SizedBox(
                width: double.infinity,
                child: ElevatedButton(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFF2D4A22),
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(vertical: 16),
                    elevation: 0,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                    ),
                  ),
                  onPressed: _isValidating ? null : _validateAndSave,
                  child: _isValidating
                      ? const SizedBox(
                          width: 22,
                          height: 22,
                          child: CircularProgressIndicator(
                            color: Colors.white,
                            strokeWidth: 2.5,
                          ),
                        )
                      : const Text(
                          '驗證金鑰並開始使用 🚀',
                          style: TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                ),
              ),
              const SizedBox(height: 20),
              Center(
                child: Text(
                  '如需協助，請聯繫應用程式開發者',
                  style: TextStyle(fontSize: 11, color: Colors.grey.shade400),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _stepLabel(String number, String label) {
    return Row(
      children: [
        Container(
          width: 28,
          height: 28,
          decoration: const BoxDecoration(
            color: Color(0xFF2D4A22),
            shape: BoxShape.circle,
          ),
          alignment: Alignment.center,
          child: Text(
            number,
            style: const TextStyle(
              color: Colors.white,
              fontWeight: FontWeight.bold,
              fontSize: 14,
            ),
          ),
        ),
        const SizedBox(width: 10),
        Text(
          label,
          style: const TextStyle(
            fontSize: 16,
            fontWeight: FontWeight.w700,
            color: Color(0xFF1B3B1A),
          ),
        ),
      ],
    );
  }

  Widget _infoRow(String emoji, String text) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(emoji, style: const TextStyle(fontSize: 15)),
        const SizedBox(width: 10),
        Expanded(
          child: Text(
            text,
            style: const TextStyle(
              fontSize: 13,
              color: Color(0xFF2D4A22),
              height: 1.5,
            ),
          ),
        ),
      ],
    );
  }
}
