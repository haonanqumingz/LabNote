import { FlutterAbility, FlutterEngine } from '@ohos/flutter_ohos';
import { GeneratedPluginRegistrant } from '../plugins/GeneratedPluginRegistrant';
import { LabNoteCapture } from './LabNoteCapture';
import { LabNoteAudio } from './LabNoteAudio';
import { LabNoteDocuments } from './LabNoteDocuments';

export default class EntryAbility extends FlutterAbility {
  private documents?: LabNoteDocuments;
  private capture?: LabNoteCapture;
  private audio?: LabNoteAudio;

  configureFlutterEngine(flutterEngine: FlutterEngine) {
    super.configureFlutterEngine(flutterEngine);
    GeneratedPluginRegistrant.registerWith(flutterEngine);
    this.releaseChannels();
    this.documents = new LabNoteDocuments(flutterEngine, this.context);
    this.capture = new LabNoteCapture(flutterEngine, this.context);
    this.audio = new LabNoteAudio(flutterEngine, this.context);
  }

  onForeground() {
    super.onForeground();
    this.audio?.onForeground();
  }

  onBackground() {
    this.audio?.onBackground();
    super.onBackground();
  }

  private releaseChannels(): void {
    this.capture?.dispose();
    this.capture = undefined;
    this.audio?.dispose();
    this.audio = undefined;
    this.documents?.dispose();
    this.documents = undefined;
  }

  cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
    this.releaseChannels();
    super.cleanUpFlutterEngine(flutterEngine);
  }
}
