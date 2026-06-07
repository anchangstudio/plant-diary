import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'plant_model.dart';
import 'plant_photo_gallery_screen.dart';
import 'services/gemini_service.dart';
import 'services/storage_service.dart';

class PlantDetailScreen extends StatefulWidget {
  final PlantItem plant;
  final List<PlantItem> allPlants; // 全部植物（用於抽屜切換）

  const PlantDetailScreen({
    super.key,
    required this.plant,
    required this.allPlants,
  });

  @override
  State<PlantDetailScreen> createState() => _PlantDetailScreenState();
}

class _PlantDetailScreenState extends State<PlantDetailScreen> {
  final _inputController = TextEditingController();
  final _scrollController = ScrollController();
  bool _isLoading = false;
  bool _infoExpanded = false;
  bool _isRefreshingInfo = false;
  Uint8List? _selectedImageBytes;
  late PlantItem _currentPlant;
  OverlayEntry? _toastEntry;

  void _clearCenterToast() {
    if (_toastEntry != null) {
      _toastEntry!.remove();
      _toastEntry = null;
    }
  }

  void _showCenterToast(String message) {
    _clearCenterToast();
    _toastEntry = OverlayEntry(
      builder: (context) => _CenterToastWidget(
        message: message,
        onDismiss: () {
          _clearCenterToast();
        },
      ),
    );
    Overlay.of(context).insert(_toastEntry!);
  }

  @override
  void initState() {
    super.initState();
    _currentPlant = widget.plant;
    // 進入頁面後，自動捲至最新對話
    WidgetsBinding.instance.addPostFrameCallback((_) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _scrollToBottom());
    });
  }

  PlantItem get plant => _currentPlant;

  @override
  void dispose() {
    _clearCenterToast();
    _inputController.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  // ── 切換植物（從抽屜選擇）──────────────────────────────────
  void _switchPlant(PlantItem newPlant) {
    Navigator.of(context).pop(); // 關閉抽屜
    if (newPlant.id != _currentPlant.id) {
      setState(() {
        _currentPlant = newPlant;
        _infoExpanded = false;
        _isLoading = false;
        _selectedImageBytes = null;
      });
      _inputController.clear();
      // 雙層 post-frame 確保內容布局完成後再捲動
      WidgetsBinding.instance.addPostFrameCallback((_) {
        WidgetsBinding.instance.addPostFrameCallback((_) => _scrollToBottom());
      });
    }
  }

  // ── 選取照片 ──────────────────────────────────────────────
  Future<void> _pickImage() async {
    final picker = ImagePicker();
    final pickedFile = await picker.pickImage(
      source: ImageSource.gallery,
      maxWidth: 800,
    );
    if (pickedFile != null) {
      final bytes = await pickedFile.readAsBytes();
      setState(() => _selectedImageBytes = bytes);
    }
  }

  // ── 重新整理培育小知識 ─────────────────────────────────────────
  Future<void> _refreshPlantInfo() async {
    setState(() => _isRefreshingInfo = true);
    final newInfo = await GeminiService.updatePlantInfoBasedOnChat(
      plant.flowerName,
      plant.chatMessages,
    );
    if (newInfo != null) {
      setState(() {
        plant.basicInfo = newInfo;
        plant.lastUpdatedAt = DateTime.now();
      });
      await StorageService.savePlants(widget.allPlants);
      if (mounted) {
        _showCenterToast('✅ 培育小知識已根據對話更新！');
      }
    } else {
      if (mounted) {
        _showCenterToast('💡 請在對話中提供更多可以讓 AI 判斷的資料，來確認植物品種喔！');
      }
    }
    if (mounted) {
      setState(() => _isRefreshingInfo = false);
    }
  }

  // ── 傳送訊息 ──────────────────────────────────────────────
  Future<void> _sendMessage() async {
    final text = _inputController.text.trim();
    if ((text.isEmpty && _selectedImageBytes == null) || _isLoading) return;

    _inputController.clear();
    final imgBytes = _selectedImageBytes;

    String? imagePath;
    if (imgBytes != null) {
      imagePath = await StorageService.saveImage(imgBytes);
    }

    final userMsg = ChatMessage(
      role: 'user',
      content: text.isEmpty ? '請幫我看看這張照片' : text,
      imagePath: imagePath,
      timestamp: DateTime.now(),
    );

    setState(() {
      plant.chatMessages.add(userMsg);
      plant.lastUpdatedAt = DateTime.now();
      _selectedImageBytes = null;
      _isLoading = true;
      // ── 照片自動記錄到相簿 ──
      if (imagePath != null) {
        plant.photoHistory.add(PlantPhoto(
          imagePath: imagePath,
          takenAt: DateTime.now(),
          messageTimestamp: userMsg.timestamp, // 紀錄對應的訊息時間戳
        ));
      }
    });

    await StorageService.savePlants(widget.allPlants);

    _scrollToBottom();

    final reply = await GeminiService.sendMessage(
      plant.flowerName,
      List.from(plant.chatMessages)..removeLast(),
      userMsg.content,
      imageBytes: imgBytes,
    );

    final aiMsg = ChatMessage(
      role: 'model',
      content: reply,
      timestamp: DateTime.now(),
    );

    if (mounted) {
      setState(() {
        plant.chatMessages.add(aiMsg);
        plant.lastUpdatedAt = DateTime.now();
        _isLoading = false;
      });
      await StorageService.savePlants(widget.allPlants);
      _scrollToBottom();
    }
  }

  void _scrollToBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scrollController.hasClients) {
        _scrollController.animateTo(
          _scrollController.position.maxScrollExtent,
          duration: const Duration(milliseconds: 300),
          curve: Curves.easeOut,
        );
      }
    });
  }

  /// 根據訊息時間戳，捣動到對應的對話氣泡
  void _jumpToMessage(DateTime messageTimestamp) {
    final msgs = plant.chatMessages;
    final idx = msgs.indexWhere(
      (m) => m.timestamp.isAtSameMomentAs(messageTimestamp),
    );
    if (idx < 0) return;
    // 計算在畫面中的實際發射位置（同步 _buildChatList 的掘前上限邏制）
    const int maxDisplay = 10;
    final total = msgs.length;
    final hiddenCount = total > maxDisplay ? total - maxDisplay : 0;
    final headerCount = hiddenCount > 0 ? 1 : 0;
    final displayIdx = idx - hiddenCount;
    if (displayIdx < 0) return; // 訊息被随捨，無法捣動
    final itemIndex = headerCount + displayIdx;
    final itemCount = headerCount + (total - hiddenCount);
    // 根據位置比例估算跡蹤對映位置
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scrollController.hasClients) {
        final max = _scrollController.position.maxScrollExtent;
        final target = (itemIndex / itemCount) * max;
        _scrollController.animateTo(
          target,
          duration: const Duration(milliseconds: 400),
          curve: Curves.easeOutCubic,
        );
      }
    });
  }

  // ── 抽屜：植物清單 ─────────────────────────────────────────
  Widget _buildDrawer() {
    return Drawer(
      width: MediaQuery.of(context).size.width * 0.85,
      backgroundColor: const Color(0xFFF4F7F4),
      child: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Header（點擊回首頁）
            InkWell(
              onTap: () {
                Navigator.of(context).pop(); // 關閉抽屜
                Navigator.of(context).pop(); // 返回首頁植物列表
              },
              borderRadius: BorderRadius.circular(16),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(20, 24, 20, 16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        const Icon(Icons.arrow_back_ios_rounded,
                            size: 15, color: Color(0xFF52796F)),
                        const SizedBox(width: 6),
                        const Text('我的植物 🌱',
                            style: TextStyle(
                                fontSize: 24,
                                fontWeight: FontWeight.w800,
                                color: Color(0xFF1B3B1A))),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Padding(
                      padding: const EdgeInsets.only(left: 21),
                      child: Text('${widget.allPlants.length} 盆植物　點此回首頁',
                          style: const TextStyle(
                              fontSize: 12, color: Color(0xFF8DA38A))),
                    ),
                  ],
                ),
              ),
            ),
            const Divider(height: 1, color: Color(0xFFE0EBE0)),
            // 植物清單
            Expanded(
              child: ListView.builder(
                padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 12),
                itemCount: widget.allPlants.length,
                itemBuilder: (_, i) {
                  final p = widget.allPlants[i];
                  final isSelected = p.id == _currentPlant.id;
                  return Container(
                    margin: const EdgeInsets.only(bottom: 4),
                    decoration: BoxDecoration(
                      color: isSelected
                          ? const Color(0xFF2D4A22).withAlpha(18)
                          : Colors.transparent,
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: ListTile(
                      shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(14)),
                      leading: Container(
                        width: 44,
                        height: 44,
                        decoration: BoxDecoration(
                          gradient: const LinearGradient(
                            colors: [Color(0xFFE8F0E6), Color(0xFFD4E2D2)],
                            begin: Alignment.topLeft,
                            end: Alignment.bottomRight,
                          ),
                          shape: BoxShape.circle,
                        ),
                        alignment: Alignment.center,
                        child: Text(p.emoji,
                            style: const TextStyle(fontSize: 22)),
                      ),
                      title: Text(p.customName,
                          style: TextStyle(
                              fontSize: 15,
                              fontWeight: isSelected
                                  ? FontWeight.w700
                                  : FontWeight.w500,
                              color: isSelected
                                  ? const Color(0xFF1B3B1A)
                                  : const Color(0xFF3A5A38))),
                      subtitle: Text(
                        '${p.chatMessages.length} 則對話',
                        style: const TextStyle(
                            fontSize: 12, color: Color(0xFF8DA38A)),
                      ),
                      trailing: isSelected
                          ? const Icon(Icons.check_circle_rounded,
                              color: Color(0xFF2D4A22), size: 20)
                          : null,
                      onTap: () => _switchPlant(p),
                    ),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFFF9FAF9),
      drawer: _buildDrawer(),
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        elevation: 0,
        foregroundColor: const Color(0xFF1B3B1A),
        automaticallyImplyLeading: false,
        leading: Builder(
          builder: (ctx) => IconButton(
            icon: const Icon(Icons.menu_rounded, size: 26),
            tooltip: '植物列表',
            onPressed: () => Scaffold.of(ctx).openDrawer(),
          ),
        ),
        title: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(plant.emoji, style: const TextStyle(fontSize: 22)),
            const SizedBox(width: 8),
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(plant.customName,
                    style: const TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.bold,
                        color: Color(0xFF1B3B1A))),
                if (plant.customName != plant.flowerName)
                  Text(plant.flowerName,
                      style: const TextStyle(
                          fontSize: 11, color: Color(0xFF8DA38A))),
              ],
            ),
          ],
        ),
        actions: [
          // 相簿 icon
          IconButton(
            icon: const Icon(Icons.photo_library_outlined),
            color: const Color(0xFF52796F),
            tooltip: '照片相簿',
            onPressed: () => Navigator.push(
              context,
              MaterialPageRoute(
                builder: (_) => PlantPhotoGalleryScreen(
                  plant: plant,
                  onJumpToMessage: (ts) {
                    Navigator.pop(context); // 關閉相簿屏幕回到對話
                    _jumpToMessage(ts);
                  },
                ),
              ),
            ),
          ),
        ],
      ),
      body: Column(
        children: [
          _buildInfoCard(),
          Expanded(
            child: plant.chatMessages.isEmpty
                ? _buildWelcome()
                : _buildChatList(),
          ),
          _buildInputBar(),
        ],
      ),
    );
  }

  // ── 基本培育小知識（可折疊）──────────────────────────────────
  Widget _buildInfoCard() {
    final info = plant.basicInfo;
    return AnimatedContainer(
      duration: const Duration(milliseconds: 250),
      margin: const EdgeInsets.fromLTRB(16, 8, 16, 8),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(24),
        boxShadow: [
          BoxShadow(
            color: const Color(0xFF2D4A22).withAlpha(10),
            blurRadius: 16,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Theme(
        data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
        child: ExpansionTile(
          initiallyExpanded: _infoExpanded,
          onExpansionChanged: (v) => setState(() => _infoExpanded = v),
          tilePadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
          leading: Container(
            width: 40,
            height: 40,
            decoration: const BoxDecoration(
              shape: BoxShape.circle,
              color: Color(0xFFF9FAF9),
            ),
            alignment: Alignment.center,
            child: Text(plant.emoji, style: const TextStyle(fontSize: 20)),
          ),
          title: Row(
            children: [
              const Text(
                '基本培育小知識',
                style: TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w700,
                  color: Color(0xFF1B3B1A),
                ),
              ),
              const SizedBox(width: 8),
              if (_infoExpanded)
                BouncyTap(
                  onTap: _isRefreshingInfo ? null : _refreshPlantInfo,
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                    decoration: BoxDecoration(
                      color: _isRefreshingInfo
                          ? const Color(0xFFF1F5F0)
                          : const Color(0xFFE8F0E6),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(
                        color: _isRefreshingInfo
                            ? const Color(0xFFE4ECE2)
                            : const Color(0xFFD4E2D2),
                      ),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        _SpinningIcon(
                          icon: Icons.sync,
                          size: 12,
                          color: _isRefreshingInfo
                              ? const Color(0xFF8DA38A)
                              : const Color(0xFF52796F),
                          isSpinning: _isRefreshingInfo,
                        ),
                        const SizedBox(width: 4),
                        Text(
                          _isRefreshingInfo ? '品種更新中...' : '品種更新',
                          style: TextStyle(
                            fontSize: 10,
                            fontWeight: FontWeight.bold,
                            color: _isRefreshingInfo
                                ? const Color(0xFF8DA38A)
                                : const Color(0xFF52796F),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
            ],
          ),
          trailing: Icon(
            _infoExpanded
                ? Icons.keyboard_arrow_up_rounded
                : Icons.keyboard_arrow_down_rounded,
            color: const Color(0xFF8DA38A),
            size: 28,
          ),
          children: [
            if (info == null)
              const Padding(
                padding: EdgeInsets.all(16),
                child: Text('培育資料載入中...',
                    style: TextStyle(color: Color(0xFF8DA38A))),
              )
            else
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                child: Column(
                  children: [
                    _infoRow('💧', '水分需求', info.waterNeeds),
                    _infoRow('☀️', '日照需求', info.sunlightNeeds),
                    _infoRow('🌸', '開花期', info.floweringPeriod),
                    _infoRow('🪨', '適合土壤', info.soilType),
                    _infoRow('📝', '注意事項', info.notes),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _infoRow(String emoji, String label, String value) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(emoji, style: const TextStyle(fontSize: 16)),
          const SizedBox(width: 12),
          SizedBox(
            width: 72,
            child: Text(label,
                style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    color: Color(0xFF52796F))),
          ),
          Expanded(
            child: Text(value,
                style: const TextStyle(
                    fontSize: 13, color: Color(0xFF1B3B1A), height: 1.4)),
          ),
        ],
      ),
    );
  }

  // ── 歡迎提示（無對話時）──────────────────────────────────────
  Widget _buildWelcome() {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Text(plant.emoji, style: const TextStyle(fontSize: 56)),
            const SizedBox(height: 16),
            Text(
              '你好！我是你的 ${plant.customName} 培育助手 🌱',
              textAlign: TextAlign.center,
              style: const TextStyle(
                  fontSize: 16,
                  color: Color(0xFF2D4A22),
                  fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 10),
            Text(
              '有任何關於培育 ${plant.flowerName} 的問題，\n都可以直接問我！',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 14, color: Colors.grey.shade600),
            ),
          ],
        ),
      ),
    );
  }

  // ── 對話泡泡列表（最多顯示近 10 筆，超出部分頂部提示）────────────
  Widget _buildChatList() {
    const int maxDisplay = 10;
    final total = plant.chatMessages.length;
    final hiddenCount = total > maxDisplay ? total - maxDisplay : 0;
    final displayMsgs = hiddenCount > 0
        ? plant.chatMessages.sublist(hiddenCount)
        : plant.chatMessages;

    // 項目結構：[?header] + messages + [?typing indicator]
    final headerCount = hiddenCount > 0 ? 1 : 0;
    final itemCount = headerCount + displayMsgs.length + (_isLoading ? 1 : 0);

    return ListView.builder(
      controller: _scrollController,
      padding: const EdgeInsets.fromLTRB(12, 12, 12, 8),
      itemCount: itemCount,
      itemBuilder: (_, i) {
        // 較早對話的提示橫幅
        if (hiddenCount > 0 && i == 0) {
          return Padding(
            padding: const EdgeInsets.symmetric(vertical: 10),
            child: Row(
              children: [
                const Expanded(child: Divider()),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  child: Text(
                    '⬆ 還有 $hiddenCount 則較早的對話',
                    style: const TextStyle(
                      fontSize: 12,
                      color: Color(0xFF8DA38A),
                    ),
                  ),
                ),
                const Expanded(child: Divider()),
              ],
            ),
          );
        }

        final msgIndex = i - headerCount;

        // AI 輸入中提示符
        if (_isLoading && msgIndex == displayMsgs.length) {
          return _buildTypingIndicator();
        }

        final msg = displayMsgs[msgIndex];
        final globalIdx = hiddenCount + msgIndex;
        return _SlideInBubble(
          key: ValueKey('msg_${msg.timestamp.millisecondsSinceEpoch}_$globalIdx'),
          child: _buildBubble(msg),
        );
      },
    );
  }


  Widget _buildBubble(ChatMessage msg) {
    final isUser = msg.role == 'user';
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(
        mainAxisAlignment:
            isUser ? MainAxisAlignment.end : MainAxisAlignment.start,
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          if (!isUser) ...[
            CircleAvatar(
              radius: 16,
              backgroundColor: const Color(0xFFD4E2D2),
              child: Text(plant.emoji, style: const TextStyle(fontSize: 16)),
            ),
            const SizedBox(width: 8),
          ],
          Flexible(
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              decoration: BoxDecoration(
                color: isUser ? const Color(0xFF2D4A22) : Colors.white,
                borderRadius: BorderRadius.only(
                  topLeft: const Radius.circular(20),
                  topRight: const Radius.circular(20),
                  bottomLeft: Radius.circular(isUser ? 20 : 6),
                  bottomRight: Radius.circular(isUser ? 6 : 20),
                ),
                boxShadow: isUser
                    ? []
                    : [
                        BoxShadow(
                          color: const Color(0xFF2D4A22).withAlpha(10),
                          blurRadius: 10,
                          offset: const Offset(0, 2),
                        ),
                      ],
              ),
              child: Column(
                crossAxisAlignment: isUser
                    ? CrossAxisAlignment.end
                    : CrossAxisAlignment.start,
                children: [
                  if (msg.imagePath != null)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(8),
                        child: FutureBuilder<Uint8List?>(
                          future: StorageService.loadImage(msg.imagePath!),
                          builder: (context, snapshot) {
                            if (snapshot.connectionState == ConnectionState.waiting) {
                              return const SizedBox(width: 200, height: 200, child: Center(child: CircularProgressIndicator()));
                            }
                            if (snapshot.hasData && snapshot.data != null) {
                              return Image.memory(
                                snapshot.data!,
                                width: 200,
                                fit: BoxFit.cover,
                              );
                            }
                            return const SizedBox(width: 200, height: 200, child: Center(child: Icon(Icons.broken_image)));
                          },
                        ),
                      ),
                    ),
                  Text(
                    msg.content,
                    style: TextStyle(
                      fontSize: 14,
                      color: isUser ? Colors.white : const Color(0xFF2D3A2E),
                      height: 1.5,
                    ),
                  ),
                ],
              ),
            ),
          ),
          if (isUser) const SizedBox(width: 8),
        ],
      ),
    );
  }

  Widget _buildTypingIndicator() {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(
        children: [
          CircleAvatar(
            radius: 16,
            backgroundColor: const Color(0xFFD4E2D2),
            child: Text(plant.emoji, style: const TextStyle(fontSize: 16)),
          ),
          const SizedBox(width: 8),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: const Color(0xFFD4E2D2)),
            ),
            child: Row(
              children: const [
                _TypingDot(delay: 0),
                SizedBox(width: 4),
                _TypingDot(delay: 200),
                SizedBox(width: 4),
                _TypingDot(delay: 400),
              ],
            ),
          ),
        ],
      ),
    );
  }

  // ── 底部輸入列 ────────────────────────────────────────────────
  Widget _buildInputBar() {
    return Container(
      margin: const EdgeInsets.fromLTRB(16, 8, 16, 24),
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(32),
        boxShadow: [
          BoxShadow(
            color: const Color(0xFF2D4A22).withAlpha(15),
            blurRadius: 20,
            offset: const Offset(0, 8),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // 照片預覽區
          if (_selectedImageBytes != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 8, left: 8, top: 8),
              child: Stack(
                children: [
                  ClipRRect(
                    borderRadius: BorderRadius.circular(12),
                    child: Image.memory(
                      _selectedImageBytes!,
                      width: 80,
                      height: 80,
                      fit: BoxFit.cover,
                    ),
                  ),
                  Positioned(
                    top: -8,
                    right: -8,
                    child: IconButton(
                      icon: const Icon(Icons.cancel, color: Colors.redAccent),
                      onPressed: () =>
                          setState(() => _selectedImageBytes = null),
                    ),
                  ),
                ],
              ),
            ),
          Row(
            children: [
              IconButton(
                icon: const Icon(Icons.add_a_photo_rounded),
                color: const Color(0xFF8DA38A),
                onPressed: _isLoading ? null : _pickImage,
              ),
              Expanded(
                child: TextField(
                  controller: _inputController,
                  enabled: !_isLoading,
                  minLines: 1,
                  maxLines: 4,
                  textInputAction: TextInputAction.send,
                  onSubmitted: (_) => _sendMessage(),
                  decoration: const InputDecoration(
                    hintText: '想問什麼？',
                    hintStyle:
                        TextStyle(fontSize: 14, color: Color(0xFFA5B8A3)),
                    border: InputBorder.none,
                    enabledBorder: InputBorder.none,
                    focusedBorder: InputBorder.none,
                    contentPadding:
                        EdgeInsets.symmetric(horizontal: 8, vertical: 12),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              BouncyTap(
                onTap: _isLoading ? null : _sendMessage,
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 200),
                  width: 44,
                  height: 44,
                  decoration: BoxDecoration(
                    color: _isLoading
                        ? const Color(0xFFD4E2D2)
                        : const Color(0xFF2D4A22),
                    shape: BoxShape.circle,
                  ),
                  child: _isLoading
                      ? const Padding(
                          padding: EdgeInsets.all(12),
                          child: CircularProgressIndicator(
                              strokeWidth: 2, color: Colors.white),
                        )
                      : const Icon(Icons.send_rounded,
                          color: Colors.white, size: 20),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _TypingDot extends StatefulWidget {
  final int delay;
  const _TypingDot({required this.delay});

  @override
  State<_TypingDot> createState() => _TypingDotState();
}

class _TypingDotState extends State<_TypingDot> with SingleTickerProviderStateMixin {
  late AnimationController _controller;
  late Animation<double> _animation;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 600),
    );
    _animation = Tween<double>(begin: 0.4, end: 1.0).animate(
      CurvedAnimation(parent: _controller, curve: Curves.easeInOut),
    );

    Future.delayed(Duration(milliseconds: widget.delay), () {
      if (mounted) {
        _controller.repeat(reverse: true);
      }
    });
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return FadeTransition(
      opacity: _animation,
      child: Container(
        width: 8,
        height: 8,
        decoration: const BoxDecoration(
          color: Color(0xFF52796F),
          shape: BoxShape.circle,
        ),
      ),
    );
  }
}

class _SlideInBubble extends StatefulWidget {
  final Widget child;
  const _SlideInBubble({super.key, required this.child});

  @override
  State<_SlideInBubble> createState() => _SlideInBubbleState();
}

class _SlideInBubbleState extends State<_SlideInBubble> with SingleTickerProviderStateMixin {
  late AnimationController _controller;
  late Animation<double> _slideAnimation;
  late Animation<double> _fadeAnimation;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 350),
    );
    _slideAnimation = Tween<double>(begin: 20.0, end: 0.0).animate(
      CurvedAnimation(parent: _controller, curve: Curves.easeOutBack),
    );
    _fadeAnimation = Tween<double>(begin: 0.0, end: 1.0).animate(
      CurvedAnimation(parent: _controller, curve: Curves.easeIn),
    );
    _controller.forward();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _controller,
      builder: (context, child) {
        return Transform.translate(
          offset: Offset(0, _slideAnimation.value),
          child: Opacity(
            opacity: _fadeAnimation.value,
            child: widget.child,
          ),
        );
      },
    );
  }
}

class _SpinningIcon extends StatefulWidget {
  final IconData icon;
  final double size;
  final Color color;
  final bool isSpinning;

  const _SpinningIcon({
    required this.icon,
    required this.size,
    required this.color,
    required this.isSpinning,
  });

  @override
  State<_SpinningIcon> createState() => _SpinningIconState();
}

class _SpinningIconState extends State<_SpinningIcon> with SingleTickerProviderStateMixin {
  late AnimationController _controller;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 1),
    );
    if (widget.isSpinning) {
      _controller.repeat();
    }
  }

  @override
  void didUpdateWidget(covariant _SpinningIcon oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.isSpinning != oldWidget.isSpinning) {
      if (widget.isSpinning) {
        _controller.repeat();
      } else {
        _controller.stop();
        _controller.reset();
      }
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return RotationTransition(
      turns: _controller,
      child: Icon(widget.icon, size: widget.size, color: widget.color),
    );
  }
}

class BouncyTap extends StatefulWidget {
  final Widget child;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  const BouncyTap({super.key, required this.child, this.onTap, this.onLongPress});

  @override
  State<BouncyTap> createState() => _BouncyTapState();
}

class _BouncyTapState extends State<BouncyTap> with SingleTickerProviderStateMixin {
  late AnimationController _controller;
  late Animation<double> _scale;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 100),
    );
    _scale = Tween<double>(begin: 1.0, end: 0.93).animate(
      CurvedAnimation(parent: _controller, curve: Curves.easeOut),
    );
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
      onLongPress: widget.onLongPress != null ? () {
        _controller.reverse();
        widget.onLongPress!();
      } : null,
      child: ScaleTransition(
        scale: _scale,
        child: widget.child,
      ),
    );
  }
}

class _CenterToastWidget extends StatefulWidget {
  final String message;
  final VoidCallback onDismiss;

  const _CenterToastWidget({
    required this.message,
    required this.onDismiss,
  });

  @override
  State<_CenterToastWidget> createState() => _CenterToastWidgetState();
}

class _CenterToastWidgetState extends State<_CenterToastWidget> with SingleTickerProviderStateMixin {
  late AnimationController _controller;
  late Animation<double> _opacity;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 300),
    );
    _opacity = Tween<double>(begin: 0.0, end: 1.0).animate(
      CurvedAnimation(parent: _controller, curve: Curves.easeIn),
    );

    _controller.forward().then((_) {
      Future.delayed(const Duration(seconds: 3), () {
        if (mounted) {
          _controller.reverse().then((_) {
            widget.onDismiss();
          });
        }
      });
    });
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      child: Material(
        color: Colors.transparent,
        child: Center(
          child: AnimatedBuilder(
            animation: _opacity,
            builder: (context, child) {
              return Opacity(
                opacity: _opacity.value,
                child: child,
              );
            },
            child: Container(
              margin: const EdgeInsets.symmetric(horizontal: 40),
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
              decoration: BoxDecoration(
                color: const Color(0xFF1B3B1A).withAlpha(235),
                borderRadius: BorderRadius.circular(20),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withAlpha(40),
                    blurRadius: 15,
                    offset: const Offset(0, 8),
                  ),
                ],
              ),
              child: Text(
                widget.message,
                textAlign: TextAlign.center,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                  height: 1.4,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
