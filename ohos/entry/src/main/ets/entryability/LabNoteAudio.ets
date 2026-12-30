import { abilityAccessCtrl, common } from '@kit.AbilityKit';
import { fileIo } from '@kit.CoreFileKit';
import { media } from '@kit.MediaKit';
import { FlutterEngine, MethodCall, MethodCallHandler, MethodChannel, MethodResult } from '@ohos/flutter_ohos';

// Dart saves a draft before start. The native layer must never discard a
// recording on release, backgrounding or interruption.
class Recording {
  path: string;
  file: fileIo.File;
  inode: bigint;

  constructor(path: string, file: fileIo.File, inode: bigint) {
    this.path = path;
    this.file = file;
    this.inode = inode;
  }
}

export class LabNoteAudio implements MethodCallHandler {
  private channel: MethodChannel;
  private context: common.UIAbilityContext;
  private serial: Promise<void> = Promise.resolve();
  private disposed: boolean = false;
  private foreground: boolean = true;
  private recorder: media.AVRecorder | null = null;
  private draft: Recording | null = null;
  private player: media.AVPlayer | null = null;
  private source: fileIo.File | null = null;
  private abortPlayback: (() => void) | null = null;
  private playEpoch: number = 0;

  constructor(engine: FlutterEngine, context: common.UIAbilityContext) {
    this.context = context;
    this.channel = new MethodChannel(engine.getDartExecutor().getBinaryMessenger(), 'org.labnote/audio');
    this.channel.setMethodCallHandler(this);
  }

  // Serialize state changes and file descriptor ownership, including callbacks
  // from an old player which may arrive after the next clip has started.
  private enqueue(operation: () => Promise<void>): void {
    this.serial = this.serial.then(operation, operation);
  }

  onForeground(): void {
    this.foreground = true;
  }

  // stopPlayer can arrive while opening a file, before AVPlayer exists.
  private cancelPendingPlay(): void {
    this.playEpoch++;
    this.abortPlayback?.();
  }

  onBackground(): void {
    this.foreground = false;
    this.cancelPendingPlay();
    this.enqueue(async () => {
      await this.interruptRecorder(this.recorder);
      await this.endPlayback(this.player, false);
    });
  }

  dispose(): void {
    this.disposed = true;
    this.channel.setMethodCallHandler(null);
    this.cancelPendingPlay();
    this.enqueue(async () => {
      await this.finishRecording();
      this.draft = null;
      await this.releasePlayer();
    });
  }

  onMethodCall(call: MethodCall, result: MethodResult): void {
    if (call.method === 'stopPlayer') this.cancelPendingPlay();
    const epoch = this.playEpoch;
    this.enqueue(async () => {
      try {
        if (this.disposed) throw new Error('Detached');
        switch (call.method) {
          case 'hasPermission':
            const reply = await abilityAccessCtrl.createAtManager()
              .requestPermissionsFromUser(this.context, ['ohos.permission.MICROPHONE']);
            result.success(this.foreground && !this.disposed && reply.authResults.length === 1 &&
              reply.authResults[0] === abilityAccessCtrl.GrantStatus.PERMISSION_GRANTED);
            return;
          case 'start':
          case 'play':
            if (!this.foreground || typeof call.args !== 'string') throw new Error('Invalid request');
            if (call.method === 'start') await this.start(call.args);
            else await this.play(call.args, epoch);
            break;
          case 'stop':
            const saved = await this.finishRecording();
            this.draft = null;
            result.success(saved);
            return;
          case 'cancel':
          case 'disposeRecorder':
            await this.finishRecording();
            if (call.method === 'cancel' && this.draft) {
              const stat = await fileIo.lstat(this.draft.path);
              if (!stat.isFile() || stat.ino !== this.draft.inode) throw new Error('Draft changed');
              await fileIo.unlink(this.draft.path);
            }
            this.draft = null;
            break;
          case 'pause':
          case 'resume':
            if (!this.player || !this.foreground) throw new Error('No player');
            if (call.method === 'pause') await this.player.pause();
            else await this.player.play();
            break;
          case 'stopPlayer':
            await this.releasePlayer();
            break;
          default:
            result.notImplemented();
            return;
        }
        result.success(null);
      } catch {
        result.error('audio', '音频操作未完成，请检查麦克风权限、文件和可用空间。', null);
      }
    });
  }

  private async open(path: string, recording: boolean): Promise<fileIo.File> {
    const root = this.context.filesDir + '/notebook-v8/';
    if (!path.startsWith(root)) throw new Error('Outside notebook');
    const name = path.substring(root.length);
    const staged = /^recording-[0-9]+\.m4a$/.test(name);
    if (!staged && (recording || !/^media\/[a-f0-9]{64}\.(m4a|wav)$/.test(name))) {
      throw new Error('Invalid audio file');
    }
    const home = await fileIo.lstat(root.slice(0, -1));
    if (!home.isDirectory() || home.isSymbolicLink()) throw new Error('Invalid notebook');
    if (!staged) {
      const folder = await fileIo.lstat(root + 'media');
      if (!folder.isDirectory() || folder.isSymbolicLink()) throw new Error('Invalid media folder');
    }
    if (recording && await fileIo.access(path)) throw new Error('Recording exists');
    const mode = recording ? fileIo.OpenMode.CREATE | fileIo.OpenMode.READ_WRITE : fileIo.OpenMode.READ_ONLY;
    return fileIo.open(path, mode | fileIo.OpenMode.NOFOLLOW);
  }

  private async start(path: string): Promise<void> {
    if (this.draft || this.player) throw new Error('Audio busy');
    const file = await this.open(path, true);
    try {
      const stat = await fileIo.stat(file.fd);
      if (!stat.isFile() || stat.size !== 0) throw new Error('Invalid recording');
      this.draft = new Recording(path, file, stat.ino);
      const recorder = await media.createAVRecorder();
      if (!recorder) throw new Error('Recorder unavailable');
      this.recorder = recorder;
      recorder.on('error', () => this.enqueue(() => this.interruptRecorder(recorder)));
      recorder.on('stateChange', (state: media.AVRecorderState) => {
        if (state === 'paused' || state === 'stopped' || state === 'error') {
          this.enqueue(() => this.interruptRecorder(recorder));
        }
      });
      const config: media.AVRecorderConfig = {
        audioSourceType: media.AudioSourceType.AUDIO_SOURCE_TYPE_MIC,
        profile: {
          audioCodec: media.CodecMimeType.AUDIO_AAC,
          fileFormat: media.ContainerFormatType.CFT_MPEG_4A,
          audioBitrate: 96000,
          audioSampleRate: 48000,
          audioChannels: 1
        },
        url: 'fd://' + file.fd.toString()
      };
      await recorder.prepare(config);
      if (!this.foreground || this.disposed) throw new Error('Background');
      await recorder.start();
    } catch {
      if (this.recorder) await this.finishRecording();
      else await fileIo.close(file);
      this.draft = null;
      throw new Error('Recording could not start');
    }
  }

  private async interruptRecorder(recorder: media.AVRecorder | null): Promise<void> {
    if (!recorder || this.recorder !== recorder) return;
    await this.finishRecording();
    if (!this.disposed) this.channel.invokeMethod('interrupted', null);
  }

  // Only report a valid result after the M4A container has been finalized.
  private async finishRecording(): Promise<string | null> {
    const recorder = this.recorder;
    const clip = this.draft;
    if (!recorder || !clip) return null;
    this.recorder = null;
    let complete = false;
    try {
      if (recorder.state === 'started' || recorder.state === 'paused') {
        await recorder.stop();
        complete = true;
      }
    } catch {
      complete = false;
    }
    try {
      await recorder.release();
    } catch {
      complete = false;
    }
    try {
      await fileIo.fsync(clip.file.fd);
      const stat = await fileIo.lstat(clip.path);
      complete = complete && stat.isFile() && stat.ino === clip.inode && stat.size > 0;
    } catch {
      complete = false;
    }
    try {
      await fileIo.close(clip.file);
    } catch {
      complete = false;
    }
    return complete ? clip.path : null;
  }

  private async play(path: string, epoch: number): Promise<void> {
    if (epoch !== this.playEpoch) throw new Error('Playback cancelled');
    if (this.recorder) throw new Error('Audio busy');
    await this.releasePlayer();
    const file = await this.open(path, false);
    this.source = file;
    try {
      const stat = await fileIo.stat(file.fd);
      if (!stat.isFile() || stat.size === 0) throw new Error('Empty audio');
      const player = await media.createAVPlayer();
      if (!player) throw new Error('Player unavailable');
      this.player = player;
      if (this.disposed || !this.foreground || epoch !== this.playEpoch) throw new Error('Playback cancelled');
      await this.beginPlayback(player, file);
    } catch {
      await this.releasePlayer();
      throw new Error('Playback could not start');
    }
  }

  // Assigning url is asynchronous. The native player must report initialized
  // before prepare, and prepared before play, even for local audio.
  private beginPlayback(player: media.AVPlayer, file: fileIo.File): Promise<void> {
    return new Promise<void>((resolve, reject) => {
      let starting = true;
      let timer: number = -1;
      const failed = (): void => {
        if (!starting) return;
        starting = false;
        clearTimeout(timer);
        this.abortPlayback = null;
        reject(new Error('Cannot play this audio'));
      };
      timer = setTimeout(failed, 12000);
      this.abortPlayback = failed;
      const finish = (error: boolean): void => {
        if (starting) failed();
        else this.enqueue(() => this.endPlayback(player, error));
      };
      try {
        player.on('error', () => finish(true));
        player.on('timeUpdate', (ms: number) => {
          if (this.player === player && !this.disposed) {
            this.channel.invokeMethod('position', Math.max(0, Math.floor(ms)));
          }
        });
        player.on('stateChange', (state: media.AVPlayerState, reason: media.StateChangeReason) => {
          if (this.player !== player || this.disposed) return;
          if (state === 'initialized' && starting) {
            player.prepare().catch(failed);
          } else if (state === 'prepared' && starting) {
            player.play().catch(failed);
          } else if (state === 'playing' && starting) {
            starting = false;
            clearTimeout(timer);
            this.abortPlayback = null;
            resolve();
          } else if (state === 'error') {
            finish(true);
          } else if (state === 'completed' || state === 'stopped' ||
            (state === 'paused' && reason === media.StateChangeReason.BACKGROUND)) {
            finish(false);
          }
        });
        player.url = 'fd://' + file.fd.toString();
      } catch {
        failed();
      }
    });
  }

  private async endPlayback(player: media.AVPlayer | null, error: boolean): Promise<void> {
    if (!player || this.player !== player) return;
    await this.releasePlayer();
    if (!this.disposed) {
      if (error) this.channel.invokeMethod('playerError', '无法继续播放，请检查录音文件。');
      else this.channel.invokeMethod('completed', null);
    }
  }

  private async releasePlayer(): Promise<void> {
    const player = this.player;
    const file = this.source;
    this.player = null;
    this.source = null;
    try {
      if (player) await player.release();
    } catch {
      // A render error can tear down the native player before this callback.
    }
    try {
      if (file) await fileIo.close(file);
    } catch {
      // Closing a read-only descriptor must not suppress the terminal event.
    }
  }
}
