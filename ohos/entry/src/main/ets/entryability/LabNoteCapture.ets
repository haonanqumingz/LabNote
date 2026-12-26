import { common } from '@kit.AbilityKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { util } from '@kit.ArkTS';
import { camera, cameraPicker } from '@kit.CameraKit';
import { fileIo, fileUri } from '@kit.CoreFileKit';
import { photoAccessHelper } from '@kit.MediaLibraryKit';
import { scanBarcode, scanCore } from '@kit.ScanKit';
import { FlutterEngine, MethodCall, MethodCallHandler, MethodChannel, MethodResult } from '@ohos/flutter_ohos';

// System pickers grant access only to the requested capture or selection.
// A picker URI can be opaque, so identify the copied bytes without re-encoding.
async function imageExtension(path: string): Promise<string> {
  const file = await fileIo.open(path, fileIo.OpenMode.READ_ONLY | fileIo.OpenMode.NOFOLLOW);
  const bytes = new Uint8Array(12);
  try {
    if (await fileIo.read(file.fd, bytes.buffer) !== bytes.length) throw new Error('Incomplete photo');
  } finally {
    await fileIo.close(file);
  }
  if (bytes[0] === 0xff && bytes[1] === 0xd8 && bytes[2] === 0xff) return 'jpg';
  const header = String.fromCharCode(bytes[0], bytes[1], bytes[2], bytes[3]);
  if (header === '\x89PNG') return 'png';
  if (header === 'GIF8') return 'gif';
  if (header.startsWith('BM')) return 'bmp';
  const brand = String.fromCharCode(bytes[8], bytes[9], bytes[10], bytes[11]);
  if (header === 'RIFF' && brand === 'WEBP') return 'webp';
  if (String.fromCharCode(bytes[4], bytes[5], bytes[6], bytes[7]) === 'ftyp') {
    if (['heic', 'heix', 'hevc', 'hevx'].includes(brand)) return 'heic';
    if (brand === 'mif1' || brand === 'msf1') return 'heif';
  }
  throw new Error('Unsupported photo format');
}

export class LabNoteCapture implements MethodCallHandler {
  private context: common.UIAbilityContext;
  private channel: MethodChannel;
  private pending: MethodResult | null = null;
  private scanning: boolean = false;
  private disposed: boolean = false;

  constructor(engine: FlutterEngine, context: common.UIAbilityContext) {
    this.context = context;
    this.channel = new MethodChannel(engine.getDartExecutor().getBinaryMessenger(), 'org.labnote/capture');
    this.channel.setMethodCallHandler(this);
  }

  dispose(): void {
    this.disposed = true;
    this.channel.setMethodCallHandler(null);
    const empty: string[] = [];
    this.pending?.success(this.scanning ? null : empty);
    this.pending = null;
  }

  onMethodCall(call: MethodCall, result: MethodResult): void {
    if (this.pending !== null || this.disposed) {
      result.error('busy', '请先完成当前操作。', null);
      return;
    }
    if (call.method !== 'camera' && call.method !== 'gallery' && call.method !== 'scan') {
      result.notImplemented();
      return;
    }
    this.pending = result;
    this.scanning = call.method === 'scan';
    this.run(call.method, result);
  }

  private async run(method: string, result: MethodResult): Promise<void> {
    let folder: string | null = null;
    try {
      if (this.scanning) {
        const code = await this.scan();
        if (!this.disposed) result.success(code);
        return;
      }
      const files: string[] = [];
      const fromCamera = method === 'camera';
      const uris: string[] = fromCamera ? [] : await this.select();
      if (this.disposed) return;
      if (fromCamera || uris.length > 0) {
        const path = this.context.cacheDir + '/labnote-capture-' + util.generateRandomUUID();
        await fileIo.mkdir(path);
        folder = path;
        if (this.disposed) return;
        if (fromCamera) {
          const photo = await this.takePhoto(path);
          if (photo !== null) files.push(photo);
        } else {
          for (let i = 0; i < uris.length; i++) {
            if (this.disposed) return;
            files.push(await this.copyPhoto(uris[i], path + '/' + i.toString()));
          }
        }
      }
      if (!this.disposed) {
        result.success(files);
        // The Dart review screen owns this batch until it is saved or dismissed.
        if (files.length > 0) folder = null;
      }
    } catch {
      if (!this.disposed) {
        if (this.scanning) {
          result.error('scan', '系统扫码不可用，请在下方手动输入电脑地址和配对码。', null);
        } else {
          result.error('photo', '未能读取照片。请检查相机、图片格式和可用空间后重试。', null);
        }
      }
    } finally {
      this.pending = null;
      if (folder !== null) {
        // Only a newly created private directory can reach this cleanup.
        try {
          await fileIo.rmdir(folder);
        } catch {
          // The OS may already have evicted this cache directory.
        }
      }
    }
  }

  private async scan(): Promise<string | null> {
    if (!scanCore.isDefaultScanSupported()) throw new Error('Unavailable scanner');
    const options: scanBarcode.ScanOptions = {
      scanTypes: [scanCore.ScanType.QR_CODE],
      enableMultiMode: false,
      enableAlbum: false
    };
    try {
      const code = await scanBarcode.startScanForResult(this.context, options);
      return code.originalValue;
    } catch (error) {
      if ((error as BusinessError).code === 1000500002) return null;
      throw new Error('Scan failed');
    }
  }

  private async select(): Promise<string[]> {
    const options = new photoAccessHelper.PhotoSelectOptions();
    options.MIMEType = photoAccessHelper.PhotoViewMIMETypes.IMAGE_TYPE;
    const selection = await new photoAccessHelper.PhotoViewPicker().select(options);
    return selection.photoUris;
  }

  private async takePhoto(folder: string): Promise<string | null> {
    const path = folder + '/0.jpg';
    const placeholder = await fileIo.open(path,
      fileIo.OpenMode.CREATE | fileIo.OpenMode.READ_WRITE | fileIo.OpenMode.NOFOLLOW);
    await fileIo.close(placeholder);
    if (this.disposed) return null;
    const profile: cameraPicker.PickerProfile = {
      cameraPosition: camera.CameraPosition.CAMERA_POSITION_BACK,
      saveUri: fileUri.getUriFromPath(path)
    };
    const photo = await cameraPicker.pick(this.context, [cameraPicker.PickerMediaType.PHOTO], profile);
    if (photo.resultCode !== 0 && !photo.resultUri) return null;
    if (photo.resultCode !== 0 || !photo.resultUri) throw new Error('Capture failed');
    // Read only the private destination provided to the system camera.
    const extension = await imageExtension(path);
    if (extension === 'jpg') return path;
    const actual = folder + '/0.' + extension;
    await fileIo.rename(path, actual);
    return actual;
  }

  private async copyPhoto(uri: string, stem: string): Promise<string> {
    if (!uri.startsWith('file://')) throw new Error('Invalid picker URI');
    const temp = stem + '.part';
    const source = await fileIo.open(uri, fileIo.OpenMode.READ_ONLY);
    try {
      const size = (await fileIo.stat(source.fd)).size;
      if (size <= 0) throw new Error('Empty photo');
      const target = await fileIo.open(temp,
        fileIo.OpenMode.CREATE | fileIo.OpenMode.WRITE_ONLY | fileIo.OpenMode.NOFOLLOW);
      try {
        await fileIo.copyFile(source.fd, target.fd);
        if ((await fileIo.stat(target.fd)).size !== size) throw new Error('Incomplete copy');
      } finally {
        await fileIo.close(target);
      }
    } finally {
      await fileIo.close(source);
    }
    const path = stem + '.' + await imageExtension(temp);
    await fileIo.rename(temp, path);
    return path;
  }
}
