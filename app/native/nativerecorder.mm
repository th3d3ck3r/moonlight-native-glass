#import <Foundation/Foundation.h>
#include "nativerecorder.h"
#include "nativebackdrop.h"
#include "nativetitlebar.h"
#include "nativeoverlay.h"
#include "../../recording/RecorderABI.h"
#include "../../recording/KeyframeRecovery.h"
#include "../../recording/FragmentCollector.h"
#include <SDL.h>
#include <dlfcn.h>
#include <atomic>
#include <shared_mutex>
#include <mutex>
#include <string>
extern "C" {
#include <libavutil/frame.h>
#include <libavutil/pixfmt.h>
}
namespace {
MLGRecorderConfig config{};
const MLGRecorderAPI* api=nullptr;
void* instance=nullptr;
void* library=nullptr;
std::shared_mutex lifetime;
std::atomic<unsigned> wanted{0};
SDL_TimerID timer=0, commandPoll=0;
std::atomic<bool> stopped{true};
mlg::KeyframeRecovery keyframeRecovery;
mlg::RecordingKeyframes recordingKeyframes;
std::string hostLabel, gameLabel; // file names and movie labels
Uint32 tick(Uint32 interval,void*) { nativeOverlayPerformAction(218);return interval; }
Uint32 pollCommand(Uint32,void*) {nativeOverlayPerformAction(218);return 0;}
void poll() {
    if(stopped.load() || !instance) return;
    wanted.store(api->interest(instance),std::memory_order_release);
    MLGRecorderStatus status{};status.size=sizeof(status);api->status(instance,&status);
    // Interest is published before requesting the frame so the recorder can
    // receive the response even when it missed the initial stream IDR.
    const bool waiting=config.mode==0 && (wanted.load()&1) && status.waiting_keyframe && !status.failed;
    const uint64_t nowMs=LiGetMicroseconds()/1000;
    const auto recovery=keyframeRecovery.update(waiting,nowMs);
    const bool periodic=config.periodic_keyframes && config.mode==0 && status.recording && !status.failed;
    const bool requestPeriodic=recordingKeyframes.update(periodic,status.can_request_keyframe && !waiting,nowMs,status.written_keyframes);
    if(recovery==mlg::KeyframeRecovery::Request) {
        SDL_LogInfo(SDL_LOG_CATEGORY_APPLICATION,"Recorder requests host keyframe for recording/replay startup or buffer recovery");
        LiRequestIdrFrame();
    } else if(recovery==mlg::KeyframeRecovery::Timeout) {
        api->command(instance,4);
    } else if(requestPeriodic) {
        api->command(instance,5);
        LiRequestIdrFrame();
    }
    nativeTitlebarSetRecording(true,status.recording,status.buffering,status.replay_ready,status.saving,status.failed,status.elapsed_seconds,status.message);
}
}
void nativeRecorderVideoConfig(int format,int width,int height,int fps) {
    config.size=sizeof(config);config.abi=MLG_RECORDER_ABI;
    // AV1/4:4:4 are explicitly gated; never silently transcode source-copy mode.
    config.codec=(format==VIDEO_FORMAT_H264)?1:((format==VIDEO_FORMAT_H265||format==VIDEO_FORMAT_H265_MAIN10)?2:0);
    config.width=width;config.height=height;config.fps=fps;
    config.hdr=format==VIDEO_FORMAT_H265_MAIN10;
}
void nativeRecorderSetLabels(const char* host,const char* game) {
    hostLabel=host ? host : ""; gameLabel=game ? game : "";
}
void nativeRecorderAudioConfig(const OPUS_MULTISTREAM_CONFIGURATION* audio) {
    config.audio_rate=audio->sampleRate;config.audio_channels=audio->channelCount;
    config.audio_streams=audio->streams;config.audio_coupled=audio->coupledStreams;config.audio_frame_samples=audio->samplesPerFrame;
    memcpy(config.audio_mapping,audio->mapping,sizeof(config.audio_mapping));
}
void nativeRecorderStart() {
    NSUserDefaults* prefs=[[[NSUserDefaults alloc] initWithSuiteName:@"com.moonlight-stream.NativeGlass.Recording"] autorelease];
    if(![prefs boolForKey:@"enabled"]) {nativeTitlebarSetRecording(false,false,false,false,false,false,0,"Enable recording in Settings before starting a stream");return;}
    NSString* path=[NSBundle.mainBundle.privateFrameworksPath stringByAppendingPathComponent:@"libMoonlightLGRecorder.dylib"];
    if(!library) library=dlopen(path.fileSystemRepresentation,RTLD_NOW|RTLD_LOCAL);
    if(library) {
        auto entry=reinterpret_cast<MLGRecorderEntry>(dlsym(library,"MoonlightLGRecorderGetAPI"));
        api=entry ? entry(MLG_RECORDER_ABI) : nullptr;
    }
    if(!api || api->size!=sizeof(MLGRecorderAPI) || api->abi!=MLG_RECORDER_ABI) {
        nativeTitlebarSetRecording(false,false,false,false,false,true,0,"Recording plugin missing or incompatible; streaming continues");return;
    }
    config.mode=[prefs integerForKey:@"mode"]==1?1:0;
    config.periodic_keyframes=config.mode==0 && [prefs boolForKey:@"periodicKeyframes"];
    config.output_codec=[prefs integerForKey:@"codec"]==2?2:1;
    unsigned resolution=[prefs integerForKey:@"resolution"];
    config.output_width=resolution==720?1280:resolution==1080?1920:resolution==1440?2560:resolution==2160?3840:0;
    config.output_height=config.output_width?resolution:0;
    unsigned fps=[prefs integerForKey:@"fps"];
    config.output_fps=(fps==30||fps==60||fps==120)?fps:0;
    config.bitrate=unsigned(MAX(5,MIN(150,[prefs objectForKey:@"bitrate"] ? [prefs integerForKey:@"bitrate"] : 30)))*1000000;
    unsigned seconds=[prefs integerForKey:@"replaySeconds"];
    config.replay_seconds=[prefs boolForKey:@"replay"] ? ((seconds==30||seconds==300)?seconds:60) : 0;
    config.memory_megabytes=256;
    NSString* directory=[prefs stringForKey:@"directory"];
    if(!directory.length) directory=[NSSearchPathForDirectoriesInDomains(NSMoviesDirectory,NSUserDomainMask,YES).firstObject stringByAppendingPathComponent:@"MoonlightLG"];
    config.directory=directory.fileSystemRepresentation;
    config.host_name=hostLabel.empty() ? nullptr : hostLabel.c_str();
    config.name_style=(uint32_t)MAX(0,MIN(3,(int)[prefs integerForKey:@"nameStyle"]));
    config.game_name=gameLabel.empty() ? nullptr : gameLabel.c_str();
    {std::unique_lock<std::shared_mutex> lock(lifetime);instance=api->create(&config);}
    if(!instance) {nativeTitlebarSetRecording(false,false,false,false,false,true,0,"Recording plugin could not start; streaming continues");return;}
    keyframeRecovery.reset();recordingKeyframes.reset();stopped.store(false);poll();timer=SDL_AddTimer(1000,tick,nullptr);
}
void nativeRecorderQuiesce() {
    // Save the header picture here, on the stream's own thread as it ends: the
    // later cleanup runs after the library is told the session finished, and
    // the engine can exit before it gets that far.
    nativeBackdropSave();
    stopped.store(true);
    keyframeRecovery.reset();recordingKeyframes.reset();
    wanted.store(0,std::memory_order_release);
    if(timer) {SDL_RemoveTimer(timer);timer=0;}
    if(commandPoll) {SDL_RemoveTimer(commandPoll);commandPoll=0;}
}
void nativeRecorderStop() {
    nativeRecorderQuiesce();
    void* ending=nullptr;
    {std::unique_lock<std::shared_mutex> lock(lifetime);ending=instance;instance=nullptr;}
    if(ending) api->destroy(ending);
    // Keep the module mapped until helper exit. AVFoundation may still be
    // unwinding a completion block after its last state access/group leave.
    api=nullptr;
}
void nativeRecorderCommand(unsigned action) {
    if(stopped.load()) return;
    if(instance && action!=218) {
        if(action==217) {keyframeRecovery.reset();recordingKeyframes.reset();}
        api->command(instance,action==217?1:2);
        if(commandPoll) SDL_RemoveTimer(commandPoll);
        commandPoll=SDL_AddTimer(20,pollCommand,nullptr);
    }
    poll();
}
void nativeRecorderVideo(PDECODE_UNIT du) {
    if(!(wanted.load(std::memory_order_acquire)&1)) return;
    std::shared_lock<std::shared_mutex> lock(lifetime,std::try_to_lock);
    if(!lock || !instance) return;
    // Keyframes can span hundreds/thousands of network fragments. Preserve
    // payload bounds without treating a 129-fragment frame as queue overload.
    thread_local mlg::FragmentCollector collector;
    const auto frame=collector.collect(du->bufferList);
    if(frame.error) {api->reject(instance,frame.error);return;}
    api->video(instance,frame.chunks,frame.count,du->rtpTimestamp,du->receiveTimeUs,du->frameType==FRAME_TYPE_IDR);
}
void nativeRecorderPixel(const AVFrame* frame) {
    nativeBackdropFrame(frame); // the computer home's header picture
    if(!(wanted.load(std::memory_order_acquire)&2)) return;
    std::shared_lock<std::shared_mutex> lock(lifetime,std::try_to_lock);
    if(!lock || !instance) return;
    if(frame->format==AV_PIX_FMT_VIDEOTOOLBOX && frame->data[3])
        api->pixel(instance,frame->data[3],uint32_t(frame->pts),LiGetMicroseconds(),LiGetCurrentHostDisplayHdrMode());
    else api->pixel(instance,nullptr,uint32_t(frame->pts),LiGetMicroseconds(),0);
}
void nativeRecorderAudio(const void* bytes,int size) {
    if(!(wanted.load(std::memory_order_acquire)&4)) return;
    std::shared_lock<std::shared_mutex> lock(lifetime,std::try_to_lock);
    if(lock && instance && size>=0) api->audio(instance,bytes,size_t(size),LiGetMicroseconds());
}
