import { common } from '@kit.AbilityKit';
import { fileIo, picker } from '@kit.CoreFileKit';
import { util } from '@kit.ArkTS';
import { FlutterEngine, MethodCall, MethodCallHandler, MethodChannel, MethodResult } from '@ohos/flutter_ohos';

interface ImportCopy {
  path: string;
  inode?: bigint;
}

class PrivatePaths implements MethodCallHandler {
  private context: common.UIAbilityContext;

  constructor(context: common.UIAbilityContext) {
    this.context = context;
  }

  onMethodCall(call: MethodCall, result: MethodResult): void {
    switch (call.method) {
      case 'support':
        result.success(this.context.filesDir);
        break;
      case 'temporary':
        result.success(this.context.cacheDir);
        break;
      default:
        result.notImplemented();
    }
  }
}

export class LabNoteDocuments implements MethodCallHandler {
  private context: common.UIAbilityContext;
  private documents: MethodChannel;
  private paths: MethodChannel;
  private pending: MethodResult | null = null;
  private disposed: boolean = false;

  constructor(engine: FlutterEngine, context: common.UIAbilityContext) {
    this.context = context;
    const messenger = engine.getDartExecutor().getBinaryMessenger();
    this.paths = new MethodChannel(messenger, 'org.labnote/paths');
    this.paths.setMethodCallHandler(new PrivatePaths(context));
    this.documents = new MethodChannel(messenger, 'org.labnote/backup');
    this.documents.setMethodCallHandler(this);
  }

  dispose(): void {
    this.disposed = true;
    this.paths.setMethodCallHandler(null);
    this.documents.setMethodCallHandler(null);
    this.pending?.success(null);
    this.pending = null;
  }

  onMethodCall(call: MethodCall, result: MethodResult): void {
    if (this.pending !== null || this.disposed) {
      result.error('busy', '请先完成当前文件选择。', null);
      return;
    }
    if (call.method !== 'open' && call.method !== 'save' && call.method !== 'saveReport') {
      result.notImplemented();
      return;
    }
    this.pending = result;
    this.transfer(call, result);
  }

  private async transfer(call: MethodCall, result: MethodResult): Promise<void> {
    const importing = call.method === 'open';
    let imported: ImportCopy | null = null;
    let value: string | null = null;
    try {
      if (importing) {
        imported = await this.importBackup();
        value = imported?.path ?? null;
      } else {
        value = await this.exportDocument(call);
      }
    } catch {
      if (!this.disposed) {
        result.error('file', importing ? '读取备份失败，请检查文件和可用空间。' :
          '导出未完成，请检查可用空间，另选新文件名并重试。', null);
      }
      return;
    } finally {
      this.pending = null;
    }
    if (!this.disposed) {
      result.success(value);
    } else if (imported !== null) {
      await this.discardImport(imported);
    }
  }

  private async choose(name: string | null): Promise<string | null> {
    if (this.disposed) return null;
    const view = new picker.DocumentViewPicker(this.context);
    let uris: string[];
    if (name === null) {
      const select = new picker.DocumentSelectOptions();
      select.maxSelectNumber = 1;
      select.fileSuffixFilters = ['.labnote'];
      uris = await view.select(select);
    } else {
      const save = new picker.DocumentSaveOptions();
      save.newFileNames = [name];
      uris = await view.save(save);
    }
    if (this.disposed || uris.length === 0 || !uris[0]) return null;
    if (uris.length !== 1 || !uris[0].startsWith('file://')) throw new Error('Invalid document URI');
    return uris[0];
  }

  // A name alone is insufficient if another file appeared while copying.
  private async matchesImport(temp: ImportCopy): Promise<boolean> {
    if (temp.inode === undefined) return false;
    const current = await fileIo.lstat(temp.path);
    return current.isFile() && current.ino === temp.inode;
  }

  private async discardImport(temp: ImportCopy): Promise<void> {
    try {
      if (await this.matchesImport(temp)) await fileIo.unlink(temp.path);
    } catch {
      // The system can evict an application cache file at any time.
    }
  }

  private async importBackup(): Promise<ImportCopy | null> {
    const uri = await this.choose(null);
    if (uri === null) return null;
    const temp: ImportCopy = {
      path: this.context.cacheDir + '/labnote-import-' + util.generateRandomUUID() + '.labnote'
    };
    if (await fileIo.access(temp.path)) throw new Error('Temporary file already exists');
    const source = await fileIo.open(uri, fileIo.OpenMode.READ_ONLY);
    try {
      try {
        await this.copy(source, temp);
      } finally {
        await fileIo.close(source);
      }
      if (!await this.matchesImport(temp)) throw new Error('Temporary copy changed');
      return temp;
    } catch {
      await this.discardImport(temp);
      throw new Error('Could not import the selected backup');
    }
  }

  private async exportDocument(call: MethodCall): Promise<string | null> {
    const path = call.args as string;
    const cache = this.context.cacheDir + '/';
    if (typeof path !== 'string' || !path.startsWith(cache)) throw new Error('Invalid cache path');
    const parts = path.substring(cache.length).split('/');
    const backup = call.method === 'save';
    const prefix = backup ? 'labnote-export-' : 'labnote-report-';
    if (parts.length !== 2 || !parts[0].startsWith(prefix) || parts[0].length === prefix.length ||
        path.includes('\\') || path.includes('\u0000')) throw new Error('Invalid export location');
    const name = parts[1];
    if (backup ? !name.endsWith('.labnote') : !name.endsWith('.html') && !name.endsWith('.csv')) {
      throw new Error('Invalid file type');
    }
    const folder = await fileIo.lstat(cache + parts[0]);
    if (!folder.isDirectory() || folder.isSymbolicLink()) throw new Error('Invalid export directory');
    const source = await fileIo.open(path, fileIo.OpenMode.READ_ONLY | fileIo.OpenMode.NOFOLLOW);
    try {
      if (!(await fileIo.stat(source.fd)).isFile()) throw new Error('Invalid source file');
      const uri = await this.choose(name);
      if (uri === null) return null;
      await this.copy(source, uri);
      return name;
    } finally {
      await fileIo.close(source);
    }
  }

  // Use the temporary picker grant while it is valid. Never return its URI to Dart.
  private async copy(source: fileIo.File, destination: string | ImportCopy): Promise<void> {
    const size = (await fileIo.stat(source.fd)).size;
    if (size <= 0) throw new Error('Empty document');
    const path = typeof destination === 'string' ? destination : destination.path;
    const mode = typeof destination === 'string' ? 0 : fileIo.OpenMode.CREATE | fileIo.OpenMode.NOFOLLOW;
    const target = await fileIo.open(path, fileIo.OpenMode.WRITE_ONLY | mode);
    try {
      const info = await fileIo.stat(target.fd);
      if (info.size !== 0) throw new Error('Destination exists');
      if (typeof destination !== 'string') {
        if (!info.isFile()) throw new Error('Invalid temporary file');
        destination.inode = info.ino;
      }
      await fileIo.copyFile(source.fd, target.fd);
      await fileIo.fsync(target.fd);
      if ((await fileIo.stat(target.fd)).size !== size) throw new Error('Incomplete copy');
    } finally {
      await fileIo.close(target);
    }
  }
}
