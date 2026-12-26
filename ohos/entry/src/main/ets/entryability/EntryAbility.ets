import { FlutterAbility, FlutterEngine } from '@ohos/flutter_ohos';
import { GeneratedPluginRegistrant } from '../plugins/GeneratedPluginRegistrant';
import { LabNoteDocuments } from './LabNoteDocuments';

export default class EntryAbility extends FlutterAbility {
  private documents?: LabNoteDocuments;

  configureFlutterEngine(flutterEngine: FlutterEngine) {
    super.configureFlutterEngine(flutterEngine);
    GeneratedPluginRegistrant.registerWith(flutterEngine);
    this.documents?.dispose();
    this.documents = new LabNoteDocuments(flutterEngine, this.context);
  }

  cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
    this.documents?.dispose();
    this.documents = undefined;
    super.cleanUpFlutterEngine(flutterEngine);
  }
}
