//
//  scummvm_speech.m
//  Lets a ScummVM game start without waiting for the Mac's voices.
//
//  ScummVM sets its text-to-speech up as it starts, on its main thread,
//  before its window, whether or not the player has turned speech on: it asks
//  macOS for a synthesizer and the list of voices. macOS answers through
//  axassetsd, which asks dasd, the Mac's one scheduler of background work,
//  and dasd can deadlock: enough requests at once use up its threads while
//  one of them waits for dasd's own answer. From then until the Mac restarts,
//  asking for the voices never returns in any login whose axassetsd started
//  since, so no ScummVM game ever showed a window there. Even when all is
//  well the older API takes over a second.
//
//  So unless the player has turned speech on, ScummVM is told the Mac has no
//  voices, which it allows for: it sets no voice, and reads nothing out.
//  ScummVM's Intel half uses NSSpeechSynthesizer, whose initialiser waits too
//  and so gives nothing back; its Apple silicon half uses
//  AVSpeechSynthesizer, where only the list of voices waits, so the
//  synthesizer stays the Mac's. That class's +initialize loads macOS's
//  TextToSpeech framework, whose category brings a +speechVoices of its own,
//  so the list is replaced once it has.
//
//  Armed in the process SCUMMVM_NO_SPEECH_EXE names, which the wrapp sets
//  when ScummVM's settings have no speech turned on (ScummVMSettings). See
//  docs/wine-in-process-helpers.md#scummvms-speech.
//
//  Built into in_process_helpers.dylib by build-in-process-helpers.sh.
//

#import <Foundation/Foundation.h>
#import <objc/runtime.h>

#include "helper_common.h"

/// `self` is left as it is: it was only allocated, and freeing a synthesizer
/// that was never set up isn't ours to trust.
static id noSynthesizer(__unsafe_unretained id self, SEL _cmd, __unsafe_unretained id voice) { return nil; }
static id noVoices(__unsafe_unretained id self, SEL _cmd) { return @[]; }
static id noDefaultVoice(__unsafe_unretained id self, SEL _cmd) { return nil; }

static BOOL replace(Method method, IMP with) {
    if (!method) return NO;
    method_setImplementation(method, with);
    return YES;
}

static void (*gSynthesizerInitialize)(__unsafe_unretained id self, SEL _cmd);

static void initializeThenNoVoices(__unsafe_unretained id self, SEL _cmd) {
    gSynthesizerInitialize(self, _cmd);
    if (!replace(class_getClassMethod(NSClassFromString(@"AVSpeechSynthesisVoice"), NSSelectorFromString(@"speechVoices")), (IMP)noVoices)) {
        helperReport("ScummVMSpeech", "warning", "no +[AVSpeechSynthesisVoice speechVoices]; ScummVM may wait for the Mac's voices as it starts");
    }
}

__attribute__((constructor))
static void scummvmSpeechInit(void) {
    if (!processRunsExeNamedBy("SCUMMVM_NO_SPEECH_EXE")) return;

    Class older = NSClassFromString(@"NSSpeechSynthesizer");
    BOOL replaced = replace(class_getInstanceMethod(older, NSSelectorFromString(@"initWithVoice:")), (IMP)noSynthesizer)
        && replace(class_getClassMethod(older, NSSelectorFromString(@"availableVoices")), (IMP)noVoices)
        && replace(class_getClassMethod(older, NSSelectorFromString(@"defaultVoice")), (IMP)noDefaultVoice);
    // Only in a ScummVM that links AVFAudio, as its Apple silicon half does.
    // objc_getClass and class_getClassMethod leave +initialize to run at
    // the class's first use, after every library has been set up.
    Class newer = objc_getClass("AVSpeechSynthesizer");
    if (newer) {
        Method initialize = class_getClassMethod(newer, @selector(initialize));
        // Its own, as NSObject's would be replaced for every class.
        if (initialize && initialize != class_getClassMethod([NSObject class], @selector(initialize))) {
            gSynthesizerInitialize = (void (*)(id, SEL))method_getImplementation(initialize);
            method_setImplementation(initialize, (IMP)initializeThenNoVoices);
        } else {
            replaced = NO;
        }
    }

    if (replaced) {
        helperReport("ScummVMSpeech", "notice", "armed: ScummVM starts without the Mac's voices");
    } else {
        helperReport("ScummVMSpeech", "warning", "macOS's speech classes aren't as expected; ScummVM may wait for the Mac's voices as it starts");
    }
}
