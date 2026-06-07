import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'plant_model.dart';
import 'services/storage_service.dart';

class PlantPhotoGalleryScreen extends StatelessWidget {
  final PlantItem plant;

  /// 點擊「跳往此段對話」時的回呼，傳入對應的訊息時間戳記
  final void Function(DateTime messageTimestamp)? onJumpToMessage;

  const PlantPhotoGalleryScreen({
    super.key,
    required this.plant,
    this.onJumpToMessage,
  });

  String _fmtDateTime(DateTime dt) {
    return '${dt.year}/${dt.month.toString().padLeft(2, '0')}/${dt.day.toString().padLeft(2, '0')}'
        '  ${dt.hour.toString().padLeft(2, '0')}:${dt.minute.toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) {
    // 最新的照片排最上面
    final photos = plant.photoHistory.reversed.toList();

    return Scaffold(
      backgroundColor: const Color(0xFFF9FAF9),
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        elevation: 0,
        foregroundColor: const Color(0xFF1B3B1A),
        title: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(plant.emoji, style: const TextStyle(fontSize: 20)),
            const SizedBox(width: 8),
            const Text('照片相簿',
                style: TextStyle(fontWeight: FontWeight.bold, fontSize: 18)),
          ],
        ),
      ),
      body: photos.isEmpty ? _buildEmpty() : _buildList(context, photos),
    );
  }

  Widget _buildEmpty() {
    return Center(
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          const Text('📷', style: TextStyle(fontSize: 64)),
          const SizedBox(height: 20),
          const Text('還沒有任何照片',
              style: TextStyle(
                  fontSize: 20,
                  fontWeight: FontWeight.w700,
                  color: Color(0xFF1B3B1A))),
          const SizedBox(height: 8),
          Text('在對話中上傳照片，就會自動記錄在這裡',
              style: TextStyle(fontSize: 13, color: Colors.grey.shade500)),
        ],
      ),
    );
  }

  Widget _buildList(BuildContext context, List<PlantPhoto> photos) {
    return ListView.builder(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
      itemCount: photos.length,
      itemBuilder: (_, i) => _buildPhotoRow(context, photos[i]),
    );
  }

  Widget _buildPhotoRow(BuildContext context, PlantPhoto photo) {
    final hasLink = photo.messageTimestamp != null && onJumpToMessage != null;

    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        boxShadow: [
          BoxShadow(
            color: const Color(0xFF2D4A22).withAlpha(12),
            blurRadius: 14,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(16),
          onTap: () => Navigator.push(
            context,
            MaterialPageRoute(
              builder: (_) => _PhotoViewScreen(photo: photo),
            ),
          ),
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Row(
              children: [
                // 縮圖
                ClipRRect(
                  borderRadius: BorderRadius.circular(10),
                  child: FutureBuilder<Uint8List?>(
                    future: StorageService.loadImage(photo.imagePath),
                    builder: (context, snapshot) {
                      if (snapshot.connectionState == ConnectionState.waiting) {
                        return const SizedBox(
                            width: 80, height: 80, child: Center(child: CircularProgressIndicator()));
                      }
                      if (snapshot.hasData && snapshot.data != null) {
                        return Image.memory(
                          snapshot.data!,
                          width: 80,
                          height: 80,
                          fit: BoxFit.cover,
                        );
                      }
                      return const SizedBox(
                          width: 80, height: 80, child: Center(child: Icon(Icons.broken_image)));
                    },
                  ),
                ),
                const SizedBox(width: 16),
                // 中間：日期 + 點擊查看大圖提示
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          const Icon(Icons.calendar_today_outlined,
                              size: 14, color: Color(0xFF52796F)),
                          const SizedBox(width: 6),
                          Expanded(
                            child: Text(
                              _fmtDateTime(photo.takenAt),
                              style: const TextStyle(
                                  fontSize: 14,
                                  fontWeight: FontWeight.w600,
                                  color: Color(0xFF1B3B1A)),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      Text('點擊查看大圖',
                          style: TextStyle(
                              fontSize: 12, color: Colors.grey.shade400)),
                    ],
                  ),
                ),
                // 右側：跳往對話按鈕（僅限有對應訊息的照片）
                if (hasLink) ...[
                  const SizedBox(width: 8),
                  GestureDetector(
                    onTap: () => onJumpToMessage!(photo.messageTimestamp!),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 10, vertical: 7),
                      decoration: BoxDecoration(
                        color: const Color(0xFF2D4A22).withAlpha(15),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(
                            color: const Color(0xFF2D4A22).withAlpha(40)),
                      ),
                      child: const Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(Icons.chat_bubble_outline_rounded,
                              size: 16, color: Color(0xFF2D4A22)),
                          SizedBox(height: 3),
                          Text(
                            '跳往\n對話',
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              fontSize: 10,
                              fontWeight: FontWeight.w600,
                              color: Color(0xFF2D4A22),
                              height: 1.3,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ] else
                  const Icon(Icons.chevron_right, color: Color(0xFFD4E2D2)),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

// ─── 全螢幕照片查看 ──────────────────────────────────────────
class _PhotoViewScreen extends StatelessWidget {
  final PlantPhoto photo;

  const _PhotoViewScreen({required this.photo});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        iconTheme: const IconThemeData(color: Colors.white),
      ),
      body: Center(
        child: InteractiveViewer(
          minScale: 0.5,
          maxScale: 4.0,
          child: FutureBuilder<Uint8List?>(
            future: StorageService.loadImage(photo.imagePath),
            builder: (context, snapshot) {
              if (snapshot.connectionState == ConnectionState.waiting) {
                return const CircularProgressIndicator();
              }
              if (snapshot.hasData && snapshot.data != null) {
                return Image.memory(snapshot.data!, fit: BoxFit.contain);
              }
              return const Icon(Icons.broken_image, size: 64, color: Colors.grey);
            },
          ),
        ),
      ),
    );
  }
}
