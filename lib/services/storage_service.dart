import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../plant_model.dart';
import 'google_service.dart';

class StorageService {
  static const String _plantsKey = 'plants_data';
  static const String _modelKey = 'preferred_gemini_model';
  static const String _apiKeyKey = 'user_gemini_api_key';

  /// 載入使用者個人 Gemini API 金鑰
  static Future<String?> loadApiKey() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      return prefs.getString(_apiKeyKey);
    } catch (e) {
      debugPrint('載入 API 金鑰失敗: $e');
      return null;
    }
  }

  /// 儲存使用者個人 Gemini API 金鑰
  static Future<void> saveApiKey(String key) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_apiKeyKey, key.trim());
    } catch (e) {
      debugPrint('儲存 API 金鑰失敗: $e');
    }
  }

  /// 清除使用者個人 Gemini API 金鑰
  static Future<void> clearApiKey() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(_apiKeyKey);
    } catch (e) {
      debugPrint('清除 API 金鑰失敗: $e');
    }
  }

  /// 載入偏好的 Gemini 模型設定
  static Future<String?> loadPreferredModel() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      return prefs.getString(_modelKey);
    } catch (e) {
      debugPrint('載入偏好模型設定失敗: $e');
      return null;
    }
  }

  /// 儲存偏好的 Gemini 模型設定
  static Future<void> savePreferredModel(String model) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_modelKey, model);
    } catch (e) {
      debugPrint('儲存偏好模型設定失敗: $e');
    }
  }

  static Future<List<PlantItem>> loadPlants() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final String? plantsJson = prefs.getString(_plantsKey);
      if (plantsJson == null) return [];
      final List<dynamic> decoded = jsonDecode(plantsJson);
      return decoded.map((e) => PlantItem.fromJson(e)).toList();
    } catch (e) {
      debugPrint('載入植物資料失敗: $e');
      return [];
    }
  }

  static Future<void> savePlants(List<PlantItem> plants) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final String encoded = jsonEncode(plants.map((e) => e.toJson()).toList());
      await prefs.setString(_plantsKey, encoded);
    } catch (e) {
      debugPrint('儲存植物資料失敗: $e');
    }
  }

  /// 儲存圖片。
  /// - Web 版：上傳至 Google Drive AppData，回傳 Drive 檔案 ID。
  /// - 原生版：存入本機檔案系統，回傳本機路徑。
  static Future<String> saveImage(Uint8List bytes) async {
    final fileName =
        'plant_image_${DateTime.now().millisecondsSinceEpoch}.jpg';

    if (kIsWeb) {
      // 上傳至 Google Drive AppData 隱藏資料夾，取得可跨裝置使用的 fileId
      final fileId = await GoogleService.saveImageToCloud(bytes, fileName);
      if (fileId != null) return fileId;
      // 若上傳失敗（例如尚未登入），退回空字串，UI 層會顯示 broken image
      debugPrint('圖片上傳 Drive 失敗，回傳空路徑');
      return '';
    } else {
      // Mobile / Desktop 存入本機檔案系統
      final directory = await getApplicationDocumentsDirectory();
      final path = '${directory.path}/$fileName';
      final file = File(path);
      await file.writeAsBytes(bytes);
      return path;
    }
  }

  /// 讀取圖片。
  /// - Web 版：從 Google Drive AppData 以 fileId 下載（附 session 快取）。
  /// - 原生版：讀取本機檔案。
  static Future<Uint8List?> loadImage(String pathOrKey) async {
    if (pathOrKey.isEmpty) return null;
    if (kIsWeb) {
      // pathOrKey 在 Web 版是 Drive fileId
      return GoogleService.loadImageFromCloud(pathOrKey);
    } else {
      final file = File(pathOrKey);
      if (await file.exists()) {
        return await file.readAsBytes();
      }
      return null;
    }
  }

  /// 刪除圖片。
  /// - Web 版：從 Google Drive AppData 刪除。
  /// - 原生版：刪除本機檔案。
  static Future<void> deleteImage(String pathOrKey) async {
    if (pathOrKey.isEmpty) return;
    if (kIsWeb) {
      await GoogleService.deleteImageFromCloud(pathOrKey);
    } else {
      final file = File(pathOrKey);
      if (await file.exists()) {
        await file.delete();
      }
    }
  }
}
