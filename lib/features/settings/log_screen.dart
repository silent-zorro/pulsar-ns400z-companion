import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../core/app_state.dart';

class LogScreen extends StatelessWidget {
  const LogScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final log = context.watch<BikeAppState>().log;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Connection log'),
        actions: [
          IconButton(
            icon: const Icon(Icons.copy),
            tooltip: 'Copy',
            onPressed: () {
              Clipboard.setData(ClipboardData(text: log.join('\n')));
              ScaffoldMessenger.of(context)
                  .showSnackBar(const SnackBar(content: Text('Log copied')));
            },
          ),
        ],
      ),
      body: log.isEmpty
          ? const Center(child: Text('Nothing yet'))
          : ListView.builder(
              reverse: true,
              padding: const EdgeInsets.all(12),
              itemCount: log.length,
              itemBuilder: (_, i) => Text(
                log[log.length - 1 - i],
                style: const TextStyle(fontFamily: 'monospace', fontSize: 12),
              ),
            ),
    );
  }
}
