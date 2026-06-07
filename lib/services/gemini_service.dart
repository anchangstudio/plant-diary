import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:google_generative_ai/google_generative_ai.dart';
import '../plant_model.dart';
import 'storage_service.dart';

class GeminiService {
  // ⚠️ 金鑰由使用者自行提供，透過 StorageService 動態載入，不在此寫死。

  // 核心免費版本預設值 (確保在任何連線失敗或抓不到模型時，都有安全的免費預設值)
  static const String defaultFreeModel = 'gemini-2.5-flash';
  
  // 離線預設備選優先級清單 (當網路不通或偵測失敗時的預設值)
  static const List<String> _defaultFallbackModels = [
    'gemini-2.5-flash',
    'gemini-2.0-flash',
    'gemini-1.5-flash',
  ];

  // 當前使用的模型變數，預設指向核心免費版本
  static String _currentModel = defaultFreeModel;

  // 實際可用的模型清單，會隨著啟動時的 API 動態偵測結果更新；若偵測失敗則退回使用預設清單
  static List<String> _activeModels = List.from(_defaultFallbackModels);

  /// 取得當前使用的模型名稱
  static String get currentModel => _currentModel;

  /// 取得目前有效的 API 金鑰（動態從 StorageService 讀取）
  static Future<String?> getApiKey() => StorageService.loadApiKey();

  /// 驗證一組 API 金鑰是否有效（發送輕量測試請求）
  static Future<bool> validateApiKey(String key) async {
    if (key.trim().isEmpty) return false;
    try {
      final model = GenerativeModel(
        model: defaultFreeModel,
        apiKey: key.trim(),
      );
      await model.generateContent([Content.text('hi')]);
      return true;
    } catch (e) {
      debugPrint('API 金鑰驗證失敗: $e');
      return false;
    }
  }

  /// 提供手動或動態設定模型名稱的介面
  static void updateModel(String modelName) {
    if (modelName.trim().isNotEmpty) {
      _currentModel = modelName.trim();
      debugPrint('Gemini 服務模型已動態更新為: $_currentModel');
    }
  }

  /// ── 花名 → emoji 對照表（建立時優先查此表）─────────────────────
  static const Map<String, String> _emojiMap = {
    '玫瑰': '🌹', '向日葵': '🌻', '鬱金香': '🌷', '菊花': '🌼',
    '梅花': '🌸', '桃花': '🌸', '蘭花': '🌺', '仙人掌': '🌵',
    '竹子': '🎋', '松樹': '🌲', '楓樹': '🍁', '迷迭香': '🌿',
    '薄荷': '🍃', '九層塔': '🌿', '黃金扁柏': '🌲', '多肉植物': '🪴',
    '蘆薈': '🪴', '草莓': '🍓', '番茄': '🍅', '辣椒': '🌶️',
    '薰衣草': '💐', '百合': '🌸', '水仙': '🌸', '茉莉': '🌸',
    '牡丹': '🌸', '紫羅蘭': '💜', '聖誕紅': '🌺', '長壽花': '🌺',
    '非洲菫': '🌸', '馬蹄蓮': '🌸', '文竹': '🌿', '黃金葛': '🍃',
    '武竹': '🌿', '幸運竹': '🎋', '吊蘭': '🌿', '常春藤': '🍃',
  };

  /// 取得該花名對應的 emoji（查表優先，找不到回傳預設）
  static String lookupEmoji(String flowerName) {
    return _emojiMap[flowerName] ?? '🌱';
  }

  /// 動態探索並設定最合適的免費 Gemini 模型
  static Future<void> initAndDetectModel() async {
    // 1. 先嘗試從本機快取載入上次配置成功的模型，若有則直接套用（加快啟動速度）
    try {
      final cachedModel = await StorageService.loadPreferredModel();
      if (cachedModel != null && cachedModel.isNotEmpty) {
        _currentModel = cachedModel;
        debugPrint('從本機快取載入 Gemini 模型配置: $_currentModel');
      }
    } catch (e) {
      debugPrint('從快取載入模型失敗，採用預設免費版: $e');
    }

    // 如果是網頁版，因為 CORS 限制通常無法直接發送 API 查詢，故直接保留預設免費版
    if (kIsWeb) {
      debugPrint('Web 環境 CORS 限制，維持預設免費版: $_currentModel');
      return;
    }

    // 2. 動態偵測需要有效的 API 金鑰
    final apiKey = await StorageService.loadApiKey();
    if (apiKey == null || apiKey.isEmpty) {
      debugPrint('尚未設定 API 金鑰，跳過模型偵測');
      return;
    }

    // 為了不阻塞啟動，此處使用 try-catch 包裹，有任何連線問題或異常均自動維持當前的免費預設值
    try {
      final url = Uri.parse(
          'https://generativelanguage.googleapis.com/v1beta/models?key=$apiKey');
      final response =
          await http.get(url).timeout(const Duration(seconds: 4));

      if (response.statusCode == 200) {
        final body = response.body;
        final Map<String, dynamic> data = jsonDecode(body);
        final List<dynamic> models = data['models'] ?? [];

        final List<String> modelNames = models
            .map((m) => m['name'] as String? ?? '')
            .where((name) => name.isNotEmpty)
            .toList();

        // 使用正規表達式動態篩選所有標準 Flash 模型 (例如 gemini-2.5-flash、gemini-3.5-flash-latest 等)
        // 並自動排除包含 exp, preview, native-audio, 8b 等特殊/測試版本的模型
        final flashRegExp =
            RegExp(r'gemini-(\d+(?:\.\d+)?)-flash(?:-latest)?$');
        final List<({String modelName, double version})> detectedFlashModels =
            [];

        for (var name in modelNames) {
          final cleanName =
              name.startsWith('models/') ? name.substring(7) : name;
          final match = flashRegExp.firstMatch(cleanName);
          if (match != null) {
            final versionStr = match.group(1);
            if (versionStr != null) {
              final version = double.tryParse(versionStr);
              if (version != null) {
                detectedFlashModels
                    .add((modelName: cleanName, version: version));
              }
            }
          }
        }

        if (detectedFlashModels.isNotEmpty) {
          // 依照版本號由大到小排序，最新版本排最前面
          detectedFlashModels.sort((a, b) => b.version.compareTo(a.version));

          final sortedNames =
              detectedFlashModels.map((m) => m.modelName).toSet().toList();

          _activeModels = sortedNames;
          _currentModel = sortedNames.first;
          await StorageService.savePreferredModel(_currentModel);
          debugPrint(
              '動態偵測成功！已自動探索可用免費 Flash 模型列表: $_activeModels，當前首選最新模型: $_currentModel');
        } else {
          debugPrint('未從 API 偵測到符合標準命名規則的 Flash 模型，維持使用預設清單');
        }
      } else {
        debugPrint(
            '查詢 Gemini 支援模型 API 失敗，StatusCode: ${response.statusCode}，維持使用當前模型: $_currentModel');
      }
    } catch (e) {
      // 網路斷線、超時或 API 錯誤時，完全不影響 App 運行，靜默退回當前預設免費版模型
      debugPrint(
          '自動偵測最新 Gemini 模型失敗 (可能為離線狀態)，已安全使用本機快取或預設版 ($_currentModel): $e');
    }
  }

  /// 執行 Gemini API 呼叫，並具備「自動自我修復與降級重試」機制
  static Future<T> _executeWithFallback<T>({
    required Future<T> Function(GenerativeModel model) action,
    Content? systemInstruction,
  }) async {
    final apiKey = await StorageService.loadApiKey();
    if (apiKey == null || apiKey.isEmpty) {
      throw Exception('NO_API_KEY');
    }
    int attempts = 0;
    while (attempts < _activeModels.length) {
      final modelName = currentModel;
      final model = GenerativeModel(
        model: modelName,
        apiKey: apiKey,
        systemInstruction: systemInstruction,
      );

      try {
        return await action(model);
      } catch (e) {
        final errorMsg = e.toString().toLowerCase();
        
        // 檢查是否是模型失效/找不到的錯誤
        final isModelError = errorMsg.contains('is not found') || 
                             errorMsg.contains('not supported') || 
                             errorMsg.contains('not_found') || 
                             errorMsg.contains('model');
                             
        if (isModelError && attempts < _activeModels.length - 1) {
          attempts++;
          
          // 尋找 _activeModels 清單中的下一個備用模型進行自我修復
          String nextModel = defaultFreeModel;
          final currentIndex = _activeModels.indexOf(modelName);
          if (currentIndex != -1 && currentIndex + 1 < _activeModels.length) {
            nextModel = _activeModels[currentIndex + 1];
          } else {
            nextModel = _activeModels[attempts % _activeModels.length];
          }
          
          debugPrint('⚠️ 模型 $modelName 呼叫失敗（可能已被 Google 停用），系統自動嘗試切換至下一備用模型 $nextModel：$e');
          updateModel(nextModel);
          await StorageService.savePreferredModel(nextModel);
          
          // 繼續進入 while 循環重試
          continue;
        }
        
        // 如果不是模型問題（例如網路斷開、配額用盡），或所有備選模型都嘗試過仍失敗，則向上拋出錯誤
        rethrow;
      }
    }
    throw Exception('所有備選的 Gemini 免費模型均無法正常呼叫');
  }

  // ── 建立植物時呼叫一次，取得基本培育資料 + emoji ──────────────
  static Future<({PlantBasicInfo info, String emoji})> initPlant(
      String flowerName) async {
    final prompt = '''你是植物培育顧問，請提供「$flowerName」的基本培育資訊與最適合的 emoji。
請特別注意：如果「$flowerName」不是任何已知的植物、花卉、蔬果、樹木、多肉植物、藻類或植物部位（例如它是家具、電器、人名、非植物食物、概念、國家等非植物事物），請務必在 JSON 中將 "isPlant" 欄位設為 false，否則設為 true。

只回覆以下 JSON 格式，不要加任何說明文字：
{
  "isPlant": true或false,
  "emoji": "一個最適合的emoji",
  "water": "水分需求（20字內）",
  "sunlight": "日照需求（20字內）",
  "floweringPeriod": "開花期（15字內，非花卉填不開花）",
  "soil": "土壤特性（25字內）",
  "notes": "注意事項（30字內）"
}''';

    try {
      return await _executeWithFallback(
        action: (model) async {
          final response = await model.generateContent([Content.text(prompt)]);
          final text = response.text ?? '';
          final jsonStr = _extractJson(text);
          final data = jsonDecode(jsonStr) as Map<String, dynamic>;

          if (data['isPlant'] == false) {
            throw Exception('NOT_A_PLANT');
          }

          // 查表優先；查不到才用 Gemini 建議的 emoji
          final tableEmoji = _emojiMap[flowerName];
          final emoji = tableEmoji ?? (data['emoji'] as String? ?? '🌱');

          return (
            info: PlantBasicInfo(
              waterNeeds: data['water'] as String? ?? '適量澆水，避免積水',
              sunlightNeeds: data['sunlight'] as String? ?? '依品種提供日照',
              floweringPeriod: data['floweringPeriod'] as String? ?? '依品種而定',
              soilType: data['soil'] as String? ?? '排水良好的培養土',
              notes: data['notes'] as String? ?? '定期觀察植物狀態',
            ),
            emoji: emoji,
          );
        },
      );
    } on Exception catch (e) {
      if (e.toString().contains('NOT_A_PLANT')) {
        rethrow;
      }
      return (
        info: PlantBasicInfo(
          waterNeeds: '適量澆水，避免積水',
          sunlightNeeds: '依品種提供日照',
          floweringPeriod: '依品種而定',
          soilType: '排水良好的培養土',
          notes: '定期觀察植物狀態',
        ),
        emoji: _emojiMap[flowerName] ?? '🌱',
      );
    } catch (_) {
      return (
        info: PlantBasicInfo(
          waterNeeds: '適量澆水，避免積水',
          sunlightNeeds: '依品種提供日照',
          floweringPeriod: '依品種而定',
          soilType: '排水良好的培養土',
          notes: '定期觀察植物狀態',
        ),
        emoji: _emojiMap[flowerName] ?? '🌱',
      );
    }
  }

  // ── 拍照辨識植物 ──────────────────────────────────────────────
  static Future<String> identifyPlant(Uint8List imageBytes, {String mimeType = 'image/jpeg'}) async {
    final prompt = '這是一張植物的照片，請告訴我這盆植物的常見中文名稱（只回答名字，例如：玫瑰、龜背芋）。如果照片裡沒有植物或是無法辨識，請回答「無法辨識」。';

    try {
      return await _executeWithFallback(
        action: (model) async {
          final inputContent = Content('user', [
            TextPart(prompt),
            DataPart(mimeType, imageBytes),
          ]);

          final response = await model.generateContent([inputContent]);
          final text = response.text?.trim() ?? '無法辨識';
          
          if (text.isEmpty) return '無法辨識';
          return text;
        },
      );
    } catch (e) {
      debugPrint('⚠️ identifyPlant 失敗（mimeType: $mimeType）: $e');
      return '無法辨識';
    }
  }

  // ── 根據對話紀錄更新培育小知識 ────────────────────────────────
  static Future<PlantBasicInfo?> updatePlantInfoBasedOnChat(
    String flowerName,
    List<ChatMessage> history,
  ) async {
    final prompt = '''
你是專業植物學家。用戶正在種植「$flowerName」。
請閱讀以下用戶與AI的歷史對話，判斷用戶是否已經明確說出或確認了這株植物的「具體品種」或「特定環境狀況」。
如果對話中包含更精確的品種資訊（例如：不是普通的玫瑰，而是迷你玫瑰），請根據你豐富的植物學知識，產生更精準的培育指南。
如果歷史對話沒有提及新品種，請優化目前的指南，並把模糊的詞語（如：依品種而定）替換成該植物最常見的通用照顧方式。

請回傳純 JSON 格式（不要包含 markdown 標籤），各欄位請提供非常簡短的摘要資訊（符合括號內的字數限制，保持版面清爽，不要有冗長文字）：
- "water": 水分需求（20字內，簡短摘要，繁體中文）
- "sunlight": 日照需求（20字內，簡短摘要，繁體中文）
- "floweringPeriod": 開花期（15字內，觀葉植物填「不開花」，簡短摘要，繁體中文）
- "soil": 適合土壤（25字內，簡短摘要，繁體中文）
- "notes": 注意事項（30字內，簡短摘要，繁體中文）

歷史對話：
${history.map((e) => '${e.role == "user" ? "用戶" : "AI"}: ${e.content}').join('\n')}
''';

    try {
      return await _executeWithFallback(
        action: (model) async {
          final response = await model.generateContent([Content.text(prompt)]);
          final text = response.text ?? '';
          final jsonStr = _extractJson(text);
          final data = jsonDecode(jsonStr) as Map<String, dynamic>;

          return PlantBasicInfo(
            waterNeeds: data['water'] as String? ?? '適量澆水，避免積水',
            sunlightNeeds: data['sunlight'] as String? ?? '依品種提供日照',
            floweringPeriod: data['floweringPeriod'] as String? ?? '依品種而定',
            soilType: data['soil'] as String? ?? '排水良好的培養土',
            notes: data['notes'] as String? ?? '定期觀察植物狀態',
          );
        },
      );
    } catch (e) {
      debugPrint('Update Plant Info Failed: $e');
      return null;
    }
  }

  // ── 對話（帶完整歷史紀錄，支援圖片）──────────────────────────────
  static Future<String> sendMessage(
    String flowerName,
    List<ChatMessage> history,
    String userMessage, {
    Uint8List? imageBytes,
  }) async {
    final systemText = '你是專業植物培育顧問，專門協助用戶種植「$flowerName」。'
        '用繁體中文回答，語氣親切自然，每次回覆250字以內，視情況可條列式說明。'
        '在適當時機，可在回覆結尾針對植物目前狀況提出一個具體的反問（例如：最近澆水頻率如何？葉子有沒有變黃？），讓對話可以延續。'
        '若問題與植物無關，請禮貌引導回到$flowerName的培育話題。'
        '如果用戶有上傳圖片，請根據圖片內容給出具體建議。';

    try {
      // 將歷史對話轉為 Gemini Content 格式
      final chatHistory = <Content>[];
      for (final msg in history) {
        if (msg.imagePath != null) {
          final bytes = await StorageService.loadImage(msg.imagePath!);
          if (bytes != null) {
            chatHistory.add(Content(msg.role, [
              TextPart(msg.content),
              DataPart('image/jpeg', bytes),
            ]));
            continue;
          }
        }
        chatHistory.add(Content(msg.role, [TextPart(msg.content)]));
      }

      late Content inputContent;
      if (imageBytes != null) {
        inputContent = Content('user', [
          TextPart(userMessage),
          DataPart('image/jpeg', imageBytes),
        ]);
      } else {
        inputContent = Content.text(userMessage);
      }

      return await _executeWithFallback(
        systemInstruction: Content.system(systemText),
        action: (model) async {
          final chat = model.startChat(history: chatHistory);
          final response = await chat.sendMessage(inputContent);
          return response.text ?? '抱歉，我現在無法回覆，請稍後再試。';
        },
      );
    } catch (e) {
      return _translateError(e.toString());
    }
  }

  // ── 工具：從文字中抽取 JSON ───────────────────────────────────
  static String _extractJson(String text) {
    final start = text.indexOf('{');
    final end = text.lastIndexOf('}');
    if (start != -1 && end > start) return text.substring(start, end + 1);
    return text;
  }

  // ── 工具：將英文錯誤訊息翻譯為親切的繁體中文 ─────────────────
  static String _translateError(String errorMsg) {
    final msg = errorMsg.toLowerCase();
    
    if (msg.contains('quota') || msg.contains('rate limit') || msg.contains('429')) {
      return '⚠️ API 免費額度已用盡或請求太頻繁，請稍後再試！';
    } else if (msg.contains('is not found') || msg.contains('not supported')) {
      return '⚠️ 找不到此 AI 模型，請確認您的 API 金鑰權限或地區支援。';
    } else if (msg.contains('api key not valid') || msg.contains('api_key_invalid')) {
      return '⚠️ API 金鑰無效，請確認您輸入的金鑰是否正確。';
    } else if (msg.contains('failed host lookup') || msg.contains('socketexception')) {
      return '⚠️ 網路連線失敗，請檢查您的網路狀態。';
    } else if (msg.contains('xmlhttprequest')) {
      return '⚠️ 發生 CORS 連線限制，請使用 Windows 桌面版執行測試。';
    }
    
    return '⚠️ 發生未知連線錯誤，請稍後再試。';
  }
}
