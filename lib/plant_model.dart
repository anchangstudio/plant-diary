// Plant Model Definition

/// 刪除理由（為未來成就系統預埋）
enum DeleteReason {
  died,        // 植物死掉了 💀
  reorganized, // 重新整理植栽 🔄
  sold,        // 我賣掉了 🏷️
}

/// 植物健康狀態
enum HealthStatus {
  unknown,  // 未設定（預設，不顯示標籤）
  good,     // 健康 🟢
  warning,  // 注意 🟡
  danger,   // 危險 🔴
}

/// 相簿照片記錄
class PlantPhoto {
  final String imagePath; // 儲存在本機的檔案路徑
  final DateTime takenAt;
  /// 對應的對話訊息時間戳記（用於「跳往此段對話」功能）
  final DateTime? messageTimestamp;

  PlantPhoto({
    required this.imagePath,
    required this.takenAt,
    this.messageTimestamp,
  });

  Map<String, dynamic> toJson() => {
        'imagePath': imagePath,
        'takenAt': takenAt.toIso8601String(),
        'messageTimestamp': messageTimestamp?.toIso8601String(),
      };

  factory PlantPhoto.fromJson(Map<String, dynamic> json) => PlantPhoto(
        imagePath: json['imagePath'],
        takenAt: DateTime.parse(json['takenAt']),
        messageTimestamp: json['messageTimestamp'] != null
            ? DateTime.parse(json['messageTimestamp'])
            : null,
      );
}

/// 植物基本培育資訊（由 Gemini 生成，建立時寫入）
class PlantBasicInfo {
  final String waterNeeds;
  final String sunlightNeeds;
  final String floweringPeriod;
  final String soilType;
  final String notes;

  const PlantBasicInfo({
    required this.waterNeeds,
    required this.sunlightNeeds,
    required this.floweringPeriod,
    required this.soilType,
    required this.notes,
  });

  Map<String, dynamic> toJson() => {
        'waterNeeds': waterNeeds,
        'sunlightNeeds': sunlightNeeds,
        'floweringPeriod': floweringPeriod,
        'soilType': soilType,
        'notes': notes,
      };

  factory PlantBasicInfo.fromJson(Map<String, dynamic> json) => PlantBasicInfo(
        waterNeeds: json['waterNeeds'] ?? '',
        sunlightNeeds: json['sunlightNeeds'] ?? '',
        floweringPeriod: json['floweringPeriod'] ?? '',
        soilType: json['soilType'] ?? '',
        notes: json['notes'] ?? '',
      );
}

/// 單筆聊天訊息
class ChatMessage {
  final String role; // 'user' 或 'model'
  final String content;
  final String? imagePath; // 儲存在本機的檔案路徑
  final DateTime timestamp;

  ChatMessage({
    required this.role,
    required this.content,
    this.imagePath,
    required this.timestamp,
  });

  Map<String, dynamic> toJson() => {
        'role': role,
        'content': content,
        'imagePath': imagePath,
        'timestamp': timestamp.toIso8601String(),
      };

  factory ChatMessage.fromJson(Map<String, dynamic> json) => ChatMessage(
        role: json['role'],
        content: json['content'],
        imagePath: json['imagePath'],
        timestamp: DateTime.parse(json['timestamp']),
      );
}

/// 一盆植物
class PlantItem {
  final String id;
  final String flowerName;  // 花名（不可改，用於 AI context）
  String customName;         // 顯示名稱（用戶可自訂）
  final String emoji;        // 圖示（建立時決定，固定不變）
  DateTime createdAt; // 用戶可修改種植日期
  DateTime lastUpdatedAt;
  PlantBasicInfo? basicInfo;
  final List<ChatMessage> chatMessages;
  final List<PlantPhoto> photoHistory; // 相簿：對話中上傳的照片記錄
  DeleteReason? deleteReason;          // 刪除理由（預埋給未來成就系統）

  HealthStatus healthStatus; // 植物健康狀態標籤

  PlantItem({
    required this.id,
    required this.flowerName,
    String? customName,
    required this.emoji,
    required this.createdAt,
    DateTime? lastUpdatedAt,
    this.basicInfo,
    List<ChatMessage>? chatMessages,
    List<PlantPhoto>? photoHistory,
    this.deleteReason,
    HealthStatus? healthStatus,
  })  : customName = customName ?? flowerName,
        lastUpdatedAt = lastUpdatedAt ?? createdAt,
        chatMessages = chatMessages ?? [],
        photoHistory = photoHistory ?? [],
        healthStatus = healthStatus ?? HealthStatus.unknown;

  Map<String, dynamic> toJson() => {
        'id': id,
        'flowerName': flowerName,
        'customName': customName,
        'emoji': emoji,
        'createdAt': createdAt.toIso8601String(),
        'lastUpdatedAt': lastUpdatedAt.toIso8601String(),
        'basicInfo': basicInfo?.toJson(),
        'chatMessages': chatMessages.map((e) => e.toJson()).toList(),
        'photoHistory': photoHistory.map((e) => e.toJson()).toList(),
        'deleteReason': deleteReason?.index,
        'healthStatus': healthStatus.index,
      };

  factory PlantItem.fromJson(Map<String, dynamic> json) => PlantItem(
        id: json['id'],
        flowerName: json['flowerName'],
        customName: json['customName'],
        emoji: json['emoji'],
        createdAt: DateTime.parse(json['createdAt']),
        lastUpdatedAt: json['lastUpdatedAt'] != null
            ? DateTime.parse(json['lastUpdatedAt'])
            : null,
        basicInfo: json['basicInfo'] != null
            ? PlantBasicInfo.fromJson(json['basicInfo'])
            : null,
        chatMessages: json['chatMessages'] != null
            ? (json['chatMessages'] as List).map((e) => ChatMessage.fromJson(e)).toList()
            : [],
        photoHistory: json['photoHistory'] != null
            ? (json['photoHistory'] as List).map((e) => PlantPhoto.fromJson(e)).toList()
            : [],
        deleteReason: json['deleteReason'] != null
            ? DeleteReason.values[json['deleteReason']]
            : null,
        healthStatus: json['healthStatus'] != null
            ? HealthStatus.values[json['healthStatus']]
            : HealthStatus.unknown,
      );
}
