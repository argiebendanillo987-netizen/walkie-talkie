import 'dart:io';
import 'dart:typed_data';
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
  final _ipController = TextEditingController();
  RawDatagramSocket? _socket;
  bool _talking = false;

  @override
  void initState() {
    super.initState();
    _setup();
  }

  Future<void> _setup() async {
    await Permission.microphone.request();
    FlutterPcmSound.setup(sampleRate: kSampleRate, channelCount: 1);
    _socket = await RawDatagramSocket.bind(InternetAddress.anyIPv4, kPort);
    _socket!.listen((event) {
      if (event == RawSocketEvent.read) {
        final d = _socket!.receive();
        if (d != null) {
          final samples = d.data.buffer.asInt16List(0, d.data.length ~/ 2);
          FlutterPcmSound.feed(PcmArrayInt16.fromList(samples));
        }
      }
    });
  }

  Future<void> _startTalking() async {
    final ip = _ipController.text.trim();
    if (ip.isEmpty) return;
    setState(() => _talking = true);
    final stream = await _recorder.startStream(const RecordConfig(
      encoder: AudioEncoder.pcm16bits,
      sampleRate: kSampleRate,
      numChannels: 1,
    ));
    stream.listen((chunk) {
      if (_talking) {
        _socket?.send(chunk, InternetAddress(ip), kPort);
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
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            children: [
              TextField(
                controller: _ipController,
                decoration: const InputDecoration(
                  labelText: "Other phone's IP address",
                ),
              ),
              const Spacer(),
              GestureDetector(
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
                    style: const TextStyle(
                        fontSize: 20, fontWeight: FontWeight.w600),
                  ),
                ),
              ),
              const Spacer(),
            ],
          ),
        ),
      ),
    );
  }
}
