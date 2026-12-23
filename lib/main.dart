import 'dart:io';
import 'package:flutter/material.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:record/record.dart';
import 'package:flutter_pcm_sound/flutter_pcm_sound.dart';

const int kPort = 45678;
const int kSampleRate = 16000;

void main() => runApp(const WalkieApp());

class WalkieApp extends StatelessWidget {
  const WalkieApp({super.key});
  @override
  Widget build(BuildContext context) => MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: ThemeData.dark(),
        home: const TalkScreen(),
      );
}

class TalkScreen extends StatefulWidget {
  const TalkScreen({super.key});
  @override
  State<TalkScreen> createState() => _TalkScreenState();
}

class _TalkScreenState extends State<TalkScreen> {
  final _recorder = AudioRecorder();
  RawDatagramSocket? _socket;
  final Set<String> _myIps = {};
  final Set<InternetAddress> _targets = {};
  bool _talking = false;

  @override
  void initState() {
    super.initState();
    _setup();
  }

  Future<void> _findNetworks() async {
    _myIps.clear();
    _targets.clear();
    final list =
        await NetworkInterface.list(type: InternetAddressType.IPv4);
    for (final net in list) {
      for (final a in net.addresses) {
        _myIps.add(a.address);
        final p = a.address.split('.');
        _targets.add(InternetAddress('${p[0]}.${p[1]}.${p[2]}.255'));
      }
    }
  }

  Future<void> _setup() async {
    await Permission.microphone.request();
    FlutterPcmSound.setup(sampleRate: kSampleRate, channelCount: 1);
    await _findNetworks();
    _socket = await RawDatagramSocket.bind(InternetAddress.anyIPv4, kPort);
    _socket!.broadcastEnabled = true;
    _socket!.listen((event) {
      if (event == RawSocketEvent.read) {
        final d = _socket!.receive();
        if (d != null && !_myIps.contains(d.address.address)) {
          final samples = d.data.buffer.asInt16List(0, d.data.length ~/ 2);
          FlutterPcmSound.feed(PcmArrayInt16.fromList(samples));
        }
      }
    });
  }

  Future<void> _startTalking() async {
    setState(() => _talking = true);
    await _findNetworks();
    final stream = await _recorder.startStream(const RecordConfig(
      encoder: AudioEncoder.pcm16bits,
      sampleRate: kSampleRate,
      numChannels: 1,
    ));
    stream.listen((chunk) {
      if (!_talking) return;
      for (final target in _targets) {
        try {
          _socket?.send(chunk, target, kPort);
        } catch (_) {}
      }
    });
  }

  Future<void> _stopTalking() async {
    setState(() => _talking = false);
    await _recorder.stop();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF0F172A),
      body: Center(
        child: GestureDetector(
          onTapDown: (_) => _startTalking(),
          onTapUp: (_) => _stopTalking(),
          onTapCancel: _stopTalking,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 150),
            width: _talking ? 190 : 200,
            height: _talking ? 190 : 200,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              gradient: LinearGradient(
                colors: _talking
                    ? [const Color(0xFFFB7185), const Color(0xFFE11D48)]
                    : [const Color(0xFF38BDF8), const Color(0xFF2563EB)],
              ),
            ),
            alignment: Alignment.center,
            child: Text(
              _talking ? 'TALKING' : 'HOLD TO TALK',
              style:
                  const TextStyle(fontSize: 20, fontWeight: FontWeight.w600),
            ),
          ),
        ),
      ),
    );
  }
}
