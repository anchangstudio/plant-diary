import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:google_sign_in/google_sign_in.dart';
import 'package:http/http.dart' as http;

/// Google 登入與雲端硬碟 AppData 備份服務
class GoogleService {
  static const String _clientId =
      '209089397169-qdnj0oh64jqr2vichccmpn3831bl554a.apps.googleusercontent.com';

  /// 備份檔名（儲存於 Google Drive AppData 隱藏資料夾）
  static const String _backupFileName = 'plant_diary_backup.json';

  static final GoogleSignIn _googleSignIn = GoogleSignIn(
    clientId: kIsWeb ? _clientId : null,
    scopes: [
      'email',
      'profile',
      'https://www.googleapis.com/auth/drive.appdata',
    ],
  );

  /// 目前登入的使用者（null 表示未登入）
  static GoogleSignInAccount? _currentUser;
  static GoogleSignInAccount? get currentUser => _currentUser;

  /// 是否已登入
  static bool get isSignedIn => _currentUser != null;

  /// Session 內的圖片記憶體快取（避免同張圖重複下載）
  static final Map<String, Uint8List> _imageCache = {};

  // ── 登入 ──────────────────────────────────────────────────────
  /// 觸發 Google 帳號登入流程。
  /// 回傳登入成功的 [GoogleSignInAccount]，若取消或失敗則回傳 null。
  static Future<GoogleSignInAccount?> signIn() async {
    // 使用者點選登入按鈕，直接觸發互動式登入流程
    _currentUser = await _googleSignIn.signIn();
    debugPrint('Google 登入成功: ${_currentUser?.displayName}');
    return _currentUser;
  }

  /// 嘗試靜默登入（不彈出 UI，若之前已授權過才會成功）。
  /// App 開啟時使用，回傳 null 表示需要手動點擊登入。
  static Future<GoogleSignInAccount?> signInSilently() async {
    try {
      _currentUser = await _googleSignIn.signInSilently();
      if (_currentUser != null) {
        debugPrint('Google 靜默登入成功: ${_currentUser?.displayName}');
      }
      return _currentUser;
    } catch (e) {
      debugPrint('Google 靜默登入失敗: $e');
      return null;
    }
  }

  /// 登出 Google 帳號
  static Future<void> signOut() async {
    try {
      await _googleSignIn.signOut();
      _currentUser = null;
      debugPrint('Google 登出成功');
    } catch (e) {
      debugPrint('Google 登出失敗: $e');
    }
  }

  // ── Access Token 取得 ─────────────────────────────────────────
  /// 取得有效的 Google OAuth2 Access Token（自動刷新）
  static Future<String?> _getAccessToken() async {
    try {
      final account = _currentUser ?? await _googleSignIn.signInSilently();
      if (account == null) return null;
      _currentUser = account;
      final auth = await account.authentication;
      return auth.accessToken;
    } catch (e) {
      debugPrint('取得 Access Token 失敗: $e');
      return null;
    }
  }

  // ── Google Drive AppData REST API ────────────────────────────
  static const String _driveApiBase =
      'https://www.googleapis.com/drive/v3';
  static const String _driveUploadBase =
      'https://www.googleapis.com/upload/drive/v3';

  /// 在 Google Drive AppData 資料夾中搜尋備份檔案，回傳檔案 ID（若不存在則回傳 null）
  static Future<String?> _findBackupFileId(String token) async {
    final uri = Uri.parse(
      '$_driveApiBase/files'
      '?spaces=appDataFolder'
      '&q=name%3D%22$_backupFileName%22'
      '&fields=files(id)',
    );
    final response = await http.get(uri, headers: {
      'Authorization': 'Bearer $token',
    });

    if (response.statusCode == 200) {
      final data = jsonDecode(response.body) as Map<String, dynamic>;
      final files = data['files'] as List<dynamic>? ?? [];
      if (files.isNotEmpty) {
        return files.first['id'] as String?;
      }
    }
    return null;
  }

  // ── 備份至雲端 ──────────────────────────────────────────────
  /// 將植物日記 JSON 資料備份至 Google Drive AppData 隱藏資料夾。
  /// 若已存在備份檔案則執行覆蓋更新（PATCH），否則建立新檔（POST）。
  static Future<bool> backupToCloud(String jsonContent) async {
    try {
      final token = await _getAccessToken();
      if (token == null) return false;

      final existingId = await _findBackupFileId(token);
      final bytes = utf8.encode(jsonContent);

      if (existingId != null) {
        // 更新既有檔案
        final uri = Uri.parse(
          '$_driveUploadBase/files/$existingId?uploadType=media',
        );
        final response = await http.patch(
          uri,
          headers: {
            'Authorization': 'Bearer $token',
            'Content-Type': 'application/json; charset=UTF-8',
          },
          body: bytes,
        );
        debugPrint('雲端備份更新: ${response.statusCode}');
        return response.statusCode == 200;
      } else {
        // 建立新檔案（multipart 上傳，帶上 metadata）
        final metadataBytes = utf8.encode(jsonEncode({
          'name': _backupFileName,
          'parents': ['appDataFolder'],
        }));

        final boundary = 'plant_diary_boundary';
        final body = [
          '--$boundary\r\n',
          'Content-Type: application/json; charset=UTF-8\r\n\r\n',
          utf8.decode(metadataBytes),
          '\r\n--$boundary\r\n',
          'Content-Type: application/json; charset=UTF-8\r\n\r\n',
          jsonContent,
          '\r\n--$boundary--',
        ].join();

        final uri = Uri.parse(
          '$_driveUploadBase/files?uploadType=multipart',
        );
        final response = await http.post(
          uri,
          headers: {
            'Authorization': 'Bearer $token',
            'Content-Type': 'multipart/related; boundary=$boundary',
          },
          body: utf8.encode(body),
        );
        debugPrint('雲端備份建立: ${response.statusCode}');
        return response.statusCode == 200;
      }
    } catch (e) {
      debugPrint('雲端備份失敗: $e');
      return false;
    }
  }

  // ── 從雲端還原 ──────────────────────────────────────────────
  /// 從 Google Drive AppData 下載備份 JSON 並回傳內容字串。
  /// 若不存在備份或發生錯誤則回傳 null。
  static Future<String?> restoreFromCloud() async {
    try {
      final token = await _getAccessToken();
      if (token == null) return null;

      final fileId = await _findBackupFileId(token);
      if (fileId == null) {
        debugPrint('雲端無備份資料');
        return null;
      }

      final uri = Uri.parse(
        '$_driveApiBase/files/$fileId?alt=media',
      );
      final response = await http.get(uri, headers: {
        'Authorization': 'Bearer $token',
      });

      if (response.statusCode == 200) {
        debugPrint('雲端還原成功');
        return utf8.decode(response.bodyBytes);
      }
      return null;
    } catch (e) {
      debugPrint('雲端還原失敗: $e');
      return null;
    }
  }

  // ── 刪除雲端備份 ─────────────────────────────────
  /// 永久删除 Google Drive AppData 中的所有備份資料（包含植物日記與金鑰）。
  static Future<bool> deleteCloudBackup() async {
    try {
      final token = await _getAccessToken();
      if (token == null) return false;

      final fileId = await _findBackupFileId(token);
      if (fileId == null) {
        debugPrint('雲端無備份資料可删除');
        return true; // 本就沒有，視為成功
      }

      final uri = Uri.parse('$_driveApiBase/files/$fileId');
      final response = await http.delete(uri, headers: {
        'Authorization': 'Bearer $token',
      });

      debugPrint('雲端備份删除: ${response.statusCode}');
      return response.statusCode == 204;
    } catch (e) {
      debugPrint('删除雲端備份失敗: $e');
      return false;
    }
  }

  // ── 圖片雲端儲存 ─────────────────────────────────
  /// 將圖片二進位資料上傳到 Google Drive AppData 隱藏資料夾。
  /// 回傳 Drive 檔案 ID（用於載入），失敗則回傳 null。
  static Future<String?> saveImageToCloud(
      Uint8List bytes, String fileName) async {
    try {
      final token = await _getAccessToken();
      if (token == null) return null;

      // 建立 multipart/related 請求體（資料 metadata + 圖片二進位）
      final metadata = jsonEncode({
        'name': fileName,
        'parents': ['appDataFolder'],
        'mimeType': 'image/jpeg',
      });
      final boundary =
          'plant_photo_boundary_${DateTime.now().millisecondsSinceEpoch}';

      final List<int> bodyBytes = [];
      bodyBytes.addAll(utf8.encode(
          '--$boundary\r\nContent-Type: application/json; charset=UTF-8\r\n\r\n$metadata\r\n--$boundary\r\nContent-Type: image/jpeg\r\n\r\n'));
      bodyBytes.addAll(bytes);
      bodyBytes.addAll(utf8.encode('\r\n--$boundary--'));

      final uri =
          Uri.parse('$_driveUploadBase/files?uploadType=multipart');
      final response = await http.post(
        uri,
        headers: {
          'Authorization': 'Bearer $token',
          'Content-Type': 'multipart/related; boundary=$boundary',
        },
        body: Uint8List.fromList(bodyBytes),
      );

      if (response.statusCode == 200) {
        final data = jsonDecode(response.body) as Map<String, dynamic>;
        final fileId = data['id'] as String?;
        if (fileId != null) {
          _imageCache[fileId] = bytes; // 加入快取
          debugPrint('圖片上傳成功: $fileId');
          return fileId;
        }
      }
      debugPrint('圖片上傳失敗: ${response.statusCode} ${response.body}');
      return null;
    } catch (e) {
      debugPrint('圖片上傳異常: $e');
      return null;
    }
  }

  /// 從 Google Drive AppData 下載圖片。
  /// 優先讀取 session 快取，避免重複下載。
  /// 回傳 null 表示找不到或發生錯誤。
  static Future<Uint8List?> loadImageFromCloud(String fileId) async {
    // 快取命中，直接回傳
    if (_imageCache.containsKey(fileId)) {
      return _imageCache[fileId];
    }
    try {
      final token = await _getAccessToken();
      if (token == null) return null;

      final uri =
          Uri.parse('$_driveApiBase/files/$fileId?alt=media');
      final response = await http.get(uri, headers: {
        'Authorization': 'Bearer $token',
      });

      if (response.statusCode == 200) {
        final imageBytes = response.bodyBytes;
        _imageCache[fileId] = imageBytes; // 存入快取
        debugPrint('圖片下載成功: $fileId');
        return imageBytes;
      }
      debugPrint('圖片下載失敗: ${response.statusCode}');
      return null;
    } catch (e) {
      debugPrint('圖片下載異常: $e');
      return null;
    }
  }

  /// 刪除 Google Drive AppData 中的指定圖片。
  static Future<bool> deleteImageFromCloud(String fileId) async {
    _imageCache.remove(fileId); // 先從快取移除
    try {
      final token = await _getAccessToken();
      if (token == null) return false;

      final uri = Uri.parse('$_driveApiBase/files/$fileId');
      final response = await http.delete(uri, headers: {
        'Authorization': 'Bearer $token',
      });

      debugPrint('圖片删除: ${response.statusCode}');
      return response.statusCode == 204;
    } catch (e) {
      debugPrint('圖片删除異常: $e');
      return false;
    }
  }
}
