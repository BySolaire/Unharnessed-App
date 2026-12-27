// La dictee en direct, avec la reconnaissance vocale d'Apple. L'application lit un petit etat :
// aucun rappel ne traverse vers Blood. Repris de la version Rust (packaging/Dictation.m).
#import <AVFoundation/AVFoundation.h>
#import <Speech/Speech.h>

enum { IDLE, ASKING, LISTENING, FINISHING, DONE, FAILED };
static AVAudioEngine *engine;
static SFSpeechRecognizer *recognizer;
static SFSpeechAudioBufferRecognitionRequest *request;
static SFSpeechRecognitionTask *task;
static NSString *said = @"";
static int state = IDLE;
static float level = 0;
static NSUInteger run = 0;

static void release_audio(void) {
    if (engine) {
        [engine.inputNode removeTapOnBus:0];
        [engine stop];
        engine = nil;
    }
}
static void fail(NSString *why) {
    release_audio();
    [task cancel];
    task = nil;
    request = nil;
    said = why;
    state = FAILED;
}
// macOS arrete un processus qui touche au micro sans ces textes.
int uh_voice_ready(void) {
    NSBundle *b = NSBundle.mainBundle;
    return [b objectForInfoDictionaryKey:@"NSMicrophoneUsageDescription"] != nil &&
           [b objectForInfoDictionaryKey:@"NSSpeechRecognitionUsageDescription"] != nil;
}
static void hear(NSUInteger mine, int32_t language, BOOL punctuation, BOOL local) {
    if (mine != run || state != ASKING) return;
    NSArray<NSString *> *locales = @[@"", @"fr-FR", @"en-US", @"es-ES", @"de-DE", @"it-IT", @"fr-CA"];
    BOOL system = language <= 0 || (NSUInteger)language >= locales.count;
    NSLocale *locale = system ? NSLocale.currentLocale : [NSLocale localeWithLocaleIdentifier:locales[language]];
    recognizer = [[SFSpeechRecognizer alloc] initWithLocale:locale];
    if (system && !recognizer) recognizer = [[SFSpeechRecognizer alloc] init];
    if (!recognizer.isAvailable) {
        fail(@"La reconnaissance vocale n’est pas disponible pour ta langue.");
        return;
    }
    if (local && !recognizer.supportsOnDeviceRecognition) {
        fail(@"Dictée hors ligne indisponible pour cette langue. Choisis une autre langue dans Réglages → Voix.");
        return;
    }
    request = [SFSpeechAudioBufferRecognitionRequest new];
    request.shouldReportPartialResults = YES;
    // La voix reste sur ce Mac chaque fois que la langue le permet.
    request.requiresOnDeviceRecognition = local || recognizer.supportsOnDeviceRecognition;
    if (@available(macOS 13, *)) request.addsPunctuation = punctuation;
    engine = [AVAudioEngine new];
    AVAudioFormat *format = [engine.inputNode outputFormatForBus:0];
    if (format.sampleRate <= 0 || format.channelCount == 0) {
        fail(@"Aucun micro trouvé.");
        return;
    }
    SFSpeechAudioBufferRecognitionRequest *target = request;
    [engine.inputNode installTapOnBus:0
                           bufferSize:1024
                               format:format
                                block:^(AVAudioPCMBuffer *buffer, AVAudioTime *when) {
                                  (void)when;
                                  [target appendAudioPCMBuffer:buffer];
                                  float *samples = buffer.floatChannelData ? buffer.floatChannelData[0] : NULL;
                                  if (!samples) return;
                                  float sum = 0;
                                  for (AVAudioFrameCount i = 0; i < buffer.frameLength; i++)
                                      sum += samples[i] * samples[i];
                                  float now = sqrtf(sum / MAX(buffer.frameLength, 1u));
                                  dispatch_async(dispatch_get_main_queue(), ^{ if (mine == run) level = now; });
                                }];
    NSError *error = nil;
    [engine prepare];
    if (![engine startAndReturnError:&error]) {
        fail(error.localizedDescription ?: @"Le micro n’a pas démarré.");
        return;
    }
    state = LISTENING;
    task = [recognizer recognitionTaskWithRequest:request
                                    resultHandler:^(SFSpeechRecognitionResult *result, NSError *problem) {
                                      if (mine != run) return;
                                      if (result) said = result.bestTranscription.formattedString;
                                      if (result.isFinal || (problem && said.length)) {
                                          release_audio();
                                          state = DONE;
                                      } else if (problem) {
                                          // Un silence ne merite pas de message.
                                          if (state == FINISHING || problem.code == 1110) {
                                              release_audio();
                                              state = DONE;
                                          } else {
                                              fail(problem.localizedDescription);
                                          }
                                      }
                                    }];
}
void uh_voice_start(int32_t language, int32_t punctuation, int32_t local) {
    if (state == LISTENING || state == ASKING || !uh_voice_ready()) return;
    NSUInteger mine = ++run;
    said = @"";
    level = 0;
    state = ASKING;
    [SFSpeechRecognizer requestAuthorization:^(SFSpeechRecognizerAuthorizationStatus status) {
      dispatch_async(dispatch_get_main_queue(), ^{
        if (mine != run) return;
        if (status != SFSpeechRecognizerAuthorizationStatusAuthorized) {
            fail(@"Autorise la reconnaissance vocale dans Réglages Système → Confidentialité.");
            return;
        }
        [AVCaptureDevice requestAccessForMediaType:AVMediaTypeAudio
                                 completionHandler:^(BOOL granted) {
                                   dispatch_async(dispatch_get_main_queue(), ^{
                                     if (mine != run) return;
                                     if (granted) hear(mine, language, punctuation != 0, local != 0);
                                     else fail(@"Autorise le micro dans Réglages Système → Confidentialité.");
                                   });
                                 }];
      });
    }];
}
// Arrete l'ecoute et attend les derniers mots.
void uh_voice_finish(void) {
    if (state == ASKING) {
        run++;
        state = DONE;
    } else if (state == LISTENING) {
        state = FINISHING;
        release_audio();
        [request endAudio];
        NSUInteger mine = run;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 3 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
          if (mine == run && state == FINISHING) state = DONE;
        });
    }
}
void uh_voice_cancel(void) {
    run++;
    release_audio();
    [task cancel];
    task = nil;
    request = nil;
    said = @"";
    state = IDLE;
}
// Le volume arrive en millioniemes.
int uh_voice_poll(uint8_t *text, size_t size, int32_t *volume) {
    if (![said getCString:(char *)text maxLength:size encoding:NSUTF8StringEncoding]) text[0] = 0;
    *volume = (int32_t)(MIN(level, 100.0f) * 1000000.0f);
    return state;
}
