import "dart:async";

import "package:flutter/material.dart";

import "../../core/theme/sadock_theme.dart";
import "../../services/event_log.dart";
import "../../services/websocket_service.dart";

class SadockCollectionsScreen extends StatefulWidget {
  const SadockCollectionsScreen({
    super.key,
    required this.engine,
    this.initialTab = 0,
  });

  final SadockEngine engine;
  final int initialTab;

  @override
  State<SadockCollectionsScreen> createState() =>
      _SadockCollectionsScreenState();
}

class _SadockCollectionsScreenState extends State<SadockCollectionsScreen> {
  List<Map<String, dynamic>> _memories = [];
  List<Map<String, dynamic>> _todos = [];
  List<Map<String, dynamic>> _reminders = [];
  bool _loading = true;
  String? _error;
  int _initialTab = 0;

  @override
  void initState() {
    super.initState();
    _initialTab = widget.initialTab < 0
        ? 0
        : widget.initialTab > 2
        ? 2
        : widget.initialTab;
    unawaited(_load());
  }

  Future<void> _load() async {
    if (mounted) {
      setState(() {
        _loading = true;
        _error = null;
      });
    }
    SadockEventLog.instance.log(
      "collections",
      "加载记忆任务提醒",
      data: {"tab": _initialTab},
    );
    try {
      final results = await Future.wait<dynamic>([
        _fetchList("memory", "memories"),
        _fetchList("task", "todos"),
        _fetchList("reminder", "reminders"),
      ]);
      if (!mounted) {
        return;
      }
      setState(() {
        _memories = _asMapList(results[0]);
        _todos = _asMapList(results[1]);
        _reminders = _asMapList(results[2]);
        _loading = false;
        _error = null;
      });
    } catch (error) {
      if (!mounted) {
        return;
      }
      setState(() {
        _loading = false;
        _error = _friendlyError(error);
      });
    }
  }

  Future<List<Map<String, dynamic>>> _fetchList(
    String name,
    String key,
  ) async {
    final response = await widget.engine.requestPart(name, {"action": "list"});
    final items = response[key];
    if (items is List) {
      return items.whereType<Map<String, dynamic>>().toList();
    }
    throw Exception(response["error"] ?? "empty response");
  }

  List<Map<String, dynamic>> _asMapList(dynamic value) {
    if (value is List) {
      return value.whereType<Map<String, dynamic>>().toList();
    }
    return [];
  }

  String _friendlyError(Object error) {
    final text = error.toString();
    if (text.contains("not connected") || text.contains("network disabled")) {
      return "本地网关未连接";
    }
    if (text.contains("timeout")) {
      return "数据请求超时";
    }
    return "数据加载失败";
  }

  @override
  Widget build(BuildContext context) {
    return DefaultTabController(
      length: 3,
      initialIndex: _initialTab,
      child: Scaffold(
        appBar: AppBar(
          title: const Text(
            "萨多克档案",
            style: TextStyle(
              color: SadockTheme.textPrimary,
              fontWeight: FontWeight.w500,
              letterSpacing: 0,
            ),
          ),
          actions: [
            IconButton(
              tooltip: "刷新",
              onPressed: _loading ? null : _load,
              icon: const Icon(Icons.refresh_rounded),
              color: SadockTheme.textSecondary,
            ),
          ],
          bottom: const TabBar(
            labelColor: SadockTheme.arcDeep,
            unselectedLabelColor: SadockTheme.textDisabled,
            indicatorColor: SadockTheme.arcReactor,
            dividerColor: Color(0x1A3A3128),
            tabs: [
              Tab(text: "记忆"),
              Tab(text: "任务"),
              Tab(text: "提醒"),
            ],
          ),
        ),
        body: _buildBody(),
      ),
    );
  }

  Widget _buildBody() {
    if (_loading) {
      return const Center(
        child: CircularProgressIndicator(color: SadockTheme.arcReactor),
      );
    }
    if (_error != null) {
      return _ErrorView(message: _error!, onRetry: _load);
    }
    return TabBarView(
      children: [
        _MemoryList(memories: _memories),
        _TodoList(todos: _todos),
        _ReminderList(reminders: _reminders),
      ],
    );
  }
}

class _MemoryList extends StatelessWidget {
  const _MemoryList({required this.memories});

  final List<Map<String, dynamic>> memories;

  @override
  Widget build(BuildContext context) {
    if (memories.isEmpty) {
      return const _EmptyState(
        icon: Icons.auto_stories_outlined,
        label: "暂无记忆",
      );
    }
    return ListView.separated(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 28),
      itemCount: memories.length,
      separatorBuilder: (_, _) => const SizedBox(height: 10),
      itemBuilder: (context, index) => _MemoryCard(memory: memories[index]),
    );
  }
}

class _MemoryCard extends StatelessWidget {
  const _MemoryCard({required this.memory});

  final Map<String, dynamic> memory;

  @override
  Widget build(BuildContext context) {
    final summary = (memory["summary"] as String? ?? "").trim();
    final importance =
        ((memory["importance"] as num?)?.toDouble() ?? 0.5).clamp(0.0, 1.0);
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: SadockTheme.glassCard(radius: 10, blur: 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(
                Icons.memory_rounded,
                size: 18,
                color: SadockTheme.thinking,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  "记忆 #${memory["id"]}",
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: SadockTheme.textSecondary,
                    fontSize: 12,
                    fontWeight: FontWeight.w500,
                    letterSpacing: 0,
                  ),
                ),
              ),
              _ImportanceBadge(value: importance),
            ],
          ),
          const SizedBox(height: 10),
          Text(
            summary.isEmpty ? "空记忆" : summary,
            style: const TextStyle(
              color: SadockTheme.textPrimary,
              fontSize: 14,
              height: 1.45,
              letterSpacing: 0,
            ),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(4),
                  child: LinearProgressIndicator(
                    value: importance,
                    minHeight: 4,
                    backgroundColor: const Color(0x1A3A3128),
                    valueColor: const AlwaysStoppedAnimation<Color>(
                      SadockTheme.arcReactor,
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Text(
                _formatTime(memory["created_at"]),
                style: const TextStyle(
                  color: SadockTheme.textDisabled,
                  fontSize: 11,
                  letterSpacing: 0,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _ImportanceBadge extends StatelessWidget {
  const _ImportanceBadge({required this.value});

  final double value;

  @override
  Widget build(BuildContext context) {
    final label = value >= 0.8
        ? "重要"
        : value >= 0.6
        ? "较重要"
        : "普通";
    final color = value >= 0.8
        ? SadockTheme.error
        : value >= 0.6
        ? SadockTheme.warning
        : SadockTheme.textSecondary;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Text(
        label,
        style: TextStyle(
          color: color,
          fontSize: 11,
          fontWeight: FontWeight.w500,
          letterSpacing: 0,
        ),
      ),
    );
  }
}

class _TodoList extends StatelessWidget {
  const _TodoList({required this.todos});

  final List<Map<String, dynamic>> todos;

  @override
  Widget build(BuildContext context) {
    if (todos.isEmpty) {
      return const _EmptyState(
        icon: Icons.checklist_rounded,
        label: "暂无任务",
      );
    }
    return ListView.separated(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 28),
      itemCount: todos.length,
      separatorBuilder: (_, _) => const SizedBox(height: 10),
      itemBuilder: (context, index) => _TodoCard(todo: todos[index]),
    );
  }
}

class _TodoCard extends StatelessWidget {
  const _TodoCard({required this.todo});

  final Map<String, dynamic> todo;

  @override
  Widget build(BuildContext context) {
    final done = ((todo["done"] as num?)?.toInt() ?? 0) == 1;
    final title = (todo["title"] as String? ?? "").trim();
    final dueText = _formatTime(todo["due_at"]);
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: SadockTheme.glassCard(radius: 10, blur: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(
            done ? Icons.check_circle_rounded : Icons.radio_button_unchecked,
            size: 22,
            color: done ? SadockTheme.thinking : SadockTheme.textDisabled,
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title.isEmpty ? "未命名任务" : title,
                  style: TextStyle(
                    color: SadockTheme.textPrimary,
                    fontSize: 14,
                    fontWeight: FontWeight.w500,
                    letterSpacing: 0,
                    decoration: done ? TextDecoration.lineThrough : null,
                    decorationColor: SadockTheme.textDisabled,
                  ),
                ),
                const SizedBox(height: 6),
                Row(
                  children: [
                    const Icon(
                      Icons.schedule_rounded,
                      size: 14,
                      color: SadockTheme.textDisabled,
                    ),
                    const SizedBox(width: 5),
                    Expanded(
                      child: Text(
                        dueText,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: SadockTheme.textSecondary,
                          fontSize: 12,
                          letterSpacing: 0,
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
            decoration: BoxDecoration(
              color: (done ? SadockTheme.thinking : SadockTheme.warning)
                  .withValues(alpha: 0.1),
              borderRadius: BorderRadius.circular(8),
            ),
            child: Text(
              done ? "已完成" : "待办",
              style: TextStyle(
                color: done ? SadockTheme.thinking : SadockTheme.warning,
                fontSize: 11,
                fontWeight: FontWeight.w500,
                letterSpacing: 0,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _ReminderList extends StatelessWidget {
  const _ReminderList({required this.reminders});

  final List<Map<String, dynamic>> reminders;

  @override
  Widget build(BuildContext context) {
    if (reminders.isEmpty) {
      return const _EmptyState(
        icon: Icons.alarm_rounded,
        label: "暂无提醒",
      );
    }
    return ListView.separated(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 28),
      itemCount: reminders.length,
      separatorBuilder: (_, _) => const SizedBox(height: 10),
      itemBuilder: (context, index) =>
          _ReminderCard(reminder: reminders[index]),
    );
  }
}

class _ReminderCard extends StatelessWidget {
  const _ReminderCard({required this.reminder});

  final Map<String, dynamic> reminder;

  @override
  Widget build(BuildContext context) {
    final status = (reminder["status"] as String? ?? "pending").toLowerCase();
    final done = status == "done";
    final title = (reminder["title"] as String? ?? "").trim();
    final channel = (reminder["channel"] as String? ?? "notification");
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: SadockTheme.glassCard(radius: 10, blur: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(
            done ? Icons.notifications_off_rounded : Icons.alarm_rounded,
            size: 22,
            color: done ? SadockTheme.textDisabled : SadockTheme.listening,
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title.isEmpty ? "未命名提醒" : title,
                  style: TextStyle(
                    color: done
                        ? SadockTheme.textDisabled
                        : SadockTheme.textPrimary,
                    fontSize: 14,
                    fontWeight: FontWeight.w500,
                    letterSpacing: 0,
                    decoration: done ? TextDecoration.lineThrough : null,
                    decorationColor: SadockTheme.textDisabled,
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  _formatTime(reminder["due_at"]),
                  style: const TextStyle(
                    color: SadockTheme.textSecondary,
                    fontSize: 12,
                    letterSpacing: 0,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  "渠道：$channel",
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: SadockTheme.textDisabled,
                    fontSize: 11,
                    letterSpacing: 0,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
            decoration: BoxDecoration(
              color: (done ? SadockTheme.textDisabled : SadockTheme.listening)
                  .withValues(alpha: 0.1),
              borderRadius: BorderRadius.circular(8),
            ),
            child: Text(
              done ? "已完成" : "待触发",
              style: TextStyle(
                color: done ? SadockTheme.textDisabled : SadockTheme.listening,
                fontSize: 11,
                fontWeight: FontWeight.w500,
                letterSpacing: 0,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _EmptyState extends StatelessWidget {
  const _EmptyState({required this.icon, required this.label});

  final IconData icon;
  final String label;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 42, color: SadockTheme.textDisabled),
          const SizedBox(height: 12),
          Text(
            label,
            style: const TextStyle(
              color: SadockTheme.textSecondary,
              fontSize: 14,
              letterSpacing: 0,
            ),
          ),
        ],
      ),
    );
  }
}

class _ErrorView extends StatelessWidget {
  const _ErrorView({required this.message, required this.onRetry});

  final String message;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(
              Icons.cloud_off_rounded,
              size: 42,
              color: SadockTheme.textDisabled,
            ),
            const SizedBox(height: 12),
            Text(
              message,
              textAlign: TextAlign.center,
              style: const TextStyle(
                color: SadockTheme.textSecondary,
                fontSize: 14,
                letterSpacing: 0,
              ),
            ),
            const SizedBox(height: 16),
            OutlinedButton.icon(
              onPressed: onRetry,
              icon: const Icon(Icons.refresh_rounded, size: 18),
              label: const Text("重试"),
              style: OutlinedButton.styleFrom(
                foregroundColor: SadockTheme.arcDeep,
                side: const BorderSide(color: SadockTheme.arcReactor),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

String _formatTime(dynamic value) {
  final raw = value?.toString() ?? "";
  final parsed = DateTime.tryParse(raw);
  if (parsed == null) {
    return raw.isEmpty ? "未设置时间" : raw;
  }
  final local = parsed.toLocal();
  String two(int number) => number.toString().padLeft(2, "0");
  return "${local.year}-${two(local.month)}-${two(local.day)} "
      "${two(local.hour)}:${two(local.minute)}";
}
