import 'dart:async';
import 'dart:isolate';

import 'package:flutter/foundation.dart' show kIsWeb;

import '../engine/morphix_state.dart';
import '../engine/solver.dart';

/// Long-lived background solver.
///
/// Building the solver's lookup tables takes about a second on a phone, so
/// instead of rebuilding them for every solve (`Isolate.run`) one worker
/// isolate is started at app launch, builds the tables once, and then serves
/// every solve request almost instantly.
class SolverService {
  SolverService._();
  static final SolverService instance = SolverService._();

  SendPort? _send;
  Completer<SendPort>? _starting;
  int _nextId = 0;
  final Map<int, Completer<SolveResult>> _pending = {};

  /// Starts the worker and builds the tables in the background. Safe to call
  /// more than once.
  Future<void> warmUp() async {
    if (kIsWeb) {
      // Browsers have no isolates: build the tables in the page, bit by bit.
      await MorphixSolver.warmUpInSlices();
      return;
    }
    try {
      await _port();
    } catch (_) {
      // [solve] falls back to a one-off isolate.
    }
  }

  /// The worker died: fail what it was doing and start afresh next time.
  void _workerGone(ReceivePort receive) {
    receive.close();
    final starting = _starting;
    _send = null;
    _starting = null;
    if (starting != null && !starting.isCompleted) {
      starting.completeError(StateError('Solver stopped'));
    }
    final waiting = _pending.values.toList();
    _pending.clear();
    for (final c in waiting) {
      c.completeError(StateError('The solver stopped. Please try again.'));
    }
  }

  Future<SendPort> _port() {
    if (_send != null) return Future.value(_send);
    if (_starting != null) return _starting!.future;
    final starting = _starting = Completer<SendPort>();
    final receive = ReceivePort();
    receive.listen((msg) {
      if (msg is SendPort) {
        _send = msg;
        starting.complete(msg);
      } else if (msg == null) {
        _workerGone(receive); // the isolate's exit message
      } else if (msg is List && msg.length == 4) {
        final c = _pending.remove(msg[0] as int);
        if (c == null) return;
        final res = msg[1];
        if (res is SolveResult) {
          c.complete(res);
        } else {
          // Only an ArgumentError carries a message written for the user.
          final text = msg[2] as String;
          c.completeError(
              msg[3] as bool ? ArgumentError(text) : StateError(text));
        }
      }
    });
    Isolate.spawn(_worker, receive.sendPort, onExit: receive.sendPort)
        .catchError((Object e) {
      receive.close();
      _starting = null;
      if (!starting.isCompleted) starting.completeError(e);
      return Isolate.current; // unreachable value; keeps the types happy
    });
    return starting.future;
  }

  /// Solves [state] in the background worker. Falls back to a one-off
  /// isolate if the worker could not be started.
  Future<SolveResult> solve(MorphixState state) async {
    if (kIsWeb) {
      await MorphixSolver.warmUpInSlices();
      // Let the page show "Working out the turns" before the solver blocks it.
      await Future<void>.delayed(const Duration(milliseconds: 100));
      return MorphixSolver.solve(state);
    }
    final SendPort port;
    try {
      port = await _port();
    } catch (_) {
      return Isolate.run(() {
        MorphixSolver.warmUp();
        return MorphixSolver.solve(state);
      });
    }
    final id = _nextId++;
    final c = _pending[id] = Completer<SolveResult>();
    port.send([id, state]);
    return c.future;
  }

  static void _worker(SendPort reply) {
    final inbox = ReceivePort();
    reply.send(inbox.sendPort);
    MorphixSolver.warmUp();
    inbox.listen((msg) {
      final id = (msg as List)[0] as int;
      final state = msg[1] as MorphixState;
      try {
        reply.send([id, MorphixSolver.solve(state), null, false]);
      } catch (e) {
        final forUser = e is ArgumentError;
        reply.send([id, null, forUser ? '${e.message}' : '$e', forUser]);
      }
    });
  }
}
