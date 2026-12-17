import "dart:math" as math;

import "package:flutter/material.dart";

import "../core/theme/sadock_theme.dart";
import "../services/websocket_service.dart";
import "voice_state.dart";

/// 顶部动态岛：胶囊态展示引擎状态，展开后提供消息流与快速输入。
class DynamicIsland extends StatefulWidget {
  const DynamicIsland({
    super.key,
    required this.connectionState,
    required this.voiceState,
    required this.recentMessages,
    required this.onSend,
    this.partsCount = 0,
    this.recognizedText = "",
    this.voiceError = "",
  });

  final SadockConnectionState connectionState;
  final FloatingBallState voiceState;
  final List<Map<String, dynamic>> recentMessages;
  final ValueChanged<String> onSend;
  final int partsCount;
  final String recognizedText;
  final String voiceError;

  @override
  State<DynamicIsland> createState() => _DynamicIslandState();
}

class _DynamicIslandState extends State<DynamicIsland>
    with SingleTickerProviderStateMixin {
  final TextEditingController _composer = TextEditingController();
  late final AnimationController _pulseController;
  bool _expanded = false;

  @override
  void initState() {
    super.initState();
    _pulseController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1400),
    )..repeat(reverse: true);
  }

  @override
  void dispose() {
    _composer.dispose();
    _pulseController.dispose();
    super.dispose();
  }

  Color get _statusColor {
    if (widget.voiceError.trim().isNotEmpty &&
        widget.voiceState != FloatingBallState.listening) {
      return SadockTheme.warning;
    }
    if (widget.voiceState == FloatingBallState.listening) {
      return SadockTheme.listening;
    }
    if (widget.voiceState == FloatingBallState.speaking) {
      return SadockTheme.arcReactor;
    }
    switch (widget.connectionState) {
      case SadockConnectionState.connected:
        return SadockTheme.arcReactor;
      case SadockConnectionState.connecting:
        return SadockTheme.thinking;
      case SadockConnectionState.disconnected:
        return SadockTheme.warning;
    }
  }

  String get _statusLabel {
    if (widget.voiceError.trim().isNotEmpty &&
        widget.voiceState != FloatingBallState.listening) {
      return "语音识别失败";
    }
    if (widget.voiceState == FloatingBallState.listening) {
      return "正在聆听";
    }
    if (widget.voiceState == FloatingBallState.speaking) {
      return "AI 回应中";
    }
    switch (widget.connectionState) {
      case SadockConnectionState.connected:
        return "SADOCK 在线";
      case SadockConnectionState.connecting:
        return "正在连接";
      case SadockConnectionState.disconnected:
        return "网关离线";
    }
  }

  void _send() {
    final text = _composer.text.trim();
    if (text.isEmpty) {
      return;
    }
    widget.onSend(text);
    _composer.clear();
  }

  @override
  Widget build(BuildContext context) {
    final screenWidth = MediaQuery.sizeOf(context).width;
    final expandedWidth = math.min(screenWidth - 32, 400.0);

    return Align(
      alignment: Alignment.topCenter,
      child: GestureDetector(
        onTap: _expanded ? null : () => setState(() => _expanded = true),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 340),
          curve: Curves.easeOutCubic,
          width: _expanded ? expandedWidth : 178,
          height: _expanded ? 252 : 38,
          padding: _expanded
              ? const EdgeInsets.fromLTRB(16, 12, 16, 14)
              : const EdgeInsets.symmetric(horizontal: 14),
          decoration: BoxDecoration(
            color: SadockTheme.bgCard,
            borderRadius: BorderRadius.circular(_expanded ? 24 : 19),
            border: Border.all(
              color: _statusColor.withValues(alpha: 0.45),
              width: 0.8,
            ),
            boxShadow: [
              BoxShadow(
                color: _statusColor.withValues(alpha: 0.12),
                blurRadius: 14,
                spreadRadius: 0,
              ),
              const BoxShadow(
                color: Color(0x1A3A3128),
                blurRadius: 12,
                offset: Offset(0, 4),
              ),
            ],
          ),
          child: _expanded ? _buildExpanded() : _buildCompact(),
        ),
      ),
    );
  }

  Widget _buildCompact() {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        _StatusPulse(color: _statusColor, controller: _pulseController),
        const SizedBox(width: 10),
        Flexible(
          child: Text(
            _statusLabel,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              color: SadockTheme.textPrimary,
              fontSize: 12,
              fontWeight: FontWeight.w500,
              letterSpacing: 0,
            ),
          ),
        ),
        const SizedBox(width: 6),
        Icon(
          Icons.expand_more_rounded,
          size: 17,
          color: SadockTheme.textSecondary,
        ),
      ],
    );
  }

  Widget? _buildVoiceNote() {
    final hasError = widget.voiceError.trim().isNotEmpty;
    final hasText = widget.recognizedText.trim().isNotEmpty;
    if (!hasError && !hasText) {
      return null;
    }
    final color = hasError ? SadockTheme.warning : SadockTheme.listening;
    final label = hasError ? widget.voiceError : widget.recognizedText;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.10),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: color.withValues(alpha: 0.28), width: 0.6),
      ),
      child: Row(
        children: [
          Icon(
            hasError ? Icons.warning_amber_rounded : Icons.hearing_rounded,
            size: 13,
            color: color,
          ),
          const SizedBox(width: 7),
          Expanded(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                color: SadockTheme.textSecondary,
                fontSize: 11,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildExpanded() {
    final messages = widget.recentMessages.reversed.take(3).toList().reversed;
    final voiceNote = _buildVoiceNote();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            _StatusPulse(color: _statusColor, controller: _pulseController),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                _statusLabel,
                style: const TextStyle(
                  color: SadockTheme.textPrimary,
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  letterSpacing: 0,
                ),
              ),
            ),
            if (widget.partsCount > 0)
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: SadockTheme.arcReactor.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(9),
                  border: Border.all(
                    color: SadockTheme.arcReactor.withValues(alpha: 0.3),
                    width: 0.6,
                  ),
                ),
                child: Text(
                  "${widget.partsCount} Parts",
                  style: const TextStyle(
                    color: SadockTheme.arcReactor,
                    fontSize: 10,
                    fontWeight: FontWeight.w600,
                    letterSpacing: 0,
                  ),
                ),
              ),
            const SizedBox(width: 6),
            GestureDetector(
              onTap: () => setState(() => _expanded = false),
              behavior: HitTestBehavior.opaque,
              child: const Padding(
                padding: EdgeInsets.all(2),
                child: Icon(
                  Icons.close_rounded,
                  size: 18,
                  color: SadockTheme.textSecondary,
                ),
              ),
            ),
          ],
        ),
        if (voiceNote != null) ...[const SizedBox(height: 10), voiceNote],
        const SizedBox(height: 12),
        Expanded(
          child: Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: BoxDecoration(
              color: SadockTheme.bgOverlay,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(
                color: SadockTheme.arcReactor.withValues(alpha: 0.12),
                width: 0.6,
              ),
            ),
            child: messages.isEmpty
                ? Center(
                    child: Text(
                      "暂无消息",
                      style: TextStyle(
                        color: SadockTheme.textDisabled,
                        fontSize: 12,
                        letterSpacing: 0,
                      ),
                    ),
                  )
                : ListView.separated(
                    padding: EdgeInsets.zero,
                    itemCount: messages.length,
                    separatorBuilder: (_, _) => const SizedBox(height: 8),
                    itemBuilder: (context, index) {
                      final message = messages.elementAt(index);
                      final role = message["role"] as String? ?? "system";
                      final content = message["content"] as String? ?? "";
                      return _MessageLine(role: role, content: content);
                    },
                  ),
          ),
        ),
        const SizedBox(height: 12),
        Row(
          children: [
            Expanded(
              child: TextField(
                controller: _composer,
                onSubmitted: (_) => _send(),
                style: const TextStyle(
                  color: SadockTheme.textPrimary,
                  fontSize: 13,
                ),
                decoration: InputDecoration(
                  isDense: true,
                  hintText: "输入消息",
                  hintStyle: const TextStyle(
                    color: SadockTheme.textDisabled,
                    fontSize: 13,
                  ),
                  filled: true,
                  fillColor: SadockTheme.bgOverlay,
                  contentPadding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 10,
                  ),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                    borderSide: BorderSide.none,
                  ),
                ),
              ),
            ),
            const SizedBox(width: 8),
            GestureDetector(
              onTap: _send,
              behavior: HitTestBehavior.opaque,
              child: Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: SadockTheme.arcReactor,
                  boxShadow: [
                    BoxShadow(
                      color: SadockTheme.arcReactor.withValues(alpha: 0.18),
                      blurRadius: 10,
                    ),
                  ],
                ),
                child: const Icon(
                  Icons.arrow_upward_rounded,
                  size: 18,
                  color: SadockTheme.onAccent,
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }
}

class _StatusPulse extends StatelessWidget {
  const _StatusPulse({required this.color, required this.controller});

  final Color color;
  final AnimationController controller;

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: controller,
      builder: (context, child) {
        final pulse = controller.value;
        return Container(
          width: 8,
          height: 8,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: color,
            boxShadow: [
              BoxShadow(
                color: color.withValues(alpha: 0.25 + pulse * 0.45),
                blurRadius: 4 + pulse * 7,
                spreadRadius: 1 + pulse * 2,
              ),
            ],
          ),
        );
      },
    );
  }
}

class _MessageLine extends StatelessWidget {
  const _MessageLine({required this.role, required this.content});

  final String role;
  final String content;

  @override
  Widget build(BuildContext context) {
    final isUser = role == "user";
    final isAssistant = role == "assistant";
    final color = isUser
        ? SadockTheme.listening
        : isAssistant
        ? SadockTheme.arcReactor
        : SadockTheme.textDisabled;
    final icon = isUser
        ? Icons.person_outline_rounded
        : isAssistant
        ? Icons.auto_awesome_rounded
        : Icons.hub_outlined;

    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: 2),
          child: Icon(icon, size: 13, color: color),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            content,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: SadockTheme.textSecondary,
              fontSize: 12,
              height: 1.35,
            ),
          ),
        ),
      ],
    );
  }
}
