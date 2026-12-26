//
//  SceneProperties.h
//  foo_wave_seekbar_mac
//
//  What the view's scene shows, as properties of the view: the tests look at
//  it from there. Included after WaveformSeekbarView.mm.
//

#pragma once

@interface WaveformSeekbarView (SceneProperties)
@property (nonatomic) double playbackPosition;    // 0.0 to 1.0
@property (nonatomic) double trackDuration;       // in seconds
@property (nonatomic) double trackBpm;            // of its BPM tag, 0 if unknown
@property (nonatomic, getter=isPlaying) BOOL playing;
@property (nonatomic, getter=isAnalyzing) BOOL analyzing;
@property (nonatomic, readonly) double zoomFactor;
@property (nonatomic) const jl::wave_seekbar::WaveformData *waveformData;
@property (nonatomic) const jl::wave_seekbar::WaveformDetail *waveformDetail;
@property (nonatomic) const jl::wave_seekbar::PhraseGrid *phraseGrid;
- (void)followLoopAt:(double)seconds;
- (double)displayedTimeFor:(double)seconds;
- (BOOL)ownSeekPendingFor:(double)time;
- (void)positionChecksStopped;
@property (nonatomic, readonly) BOOL designActive, designWaiting;
@end
@implementation WaveformSeekbarView (SceneProperties)
- (const jl::wave_seekbar::WaveformData *)waveformData { return self.scene.waveform(); }
- (void)setWaveformData:(const jl::wave_seekbar::WaveformData *)waveformData { self.scene.setWaveform(waveformData); }
- (const jl::wave_seekbar::WaveformDetail *)waveformDetail { return self.scene.detail(); }
- (void)setWaveformDetail:(const jl::wave_seekbar::WaveformDetail *)waveformDetail { self.scene.setDetail(waveformDetail); }
- (const jl::wave_seekbar::PhraseGrid *)phraseGrid { return self.scene.phraseGrid(); }
- (void)setPhraseGrid:(const jl::wave_seekbar::PhraseGrid *)phraseGrid { self.scene.setPhraseGrid(phraseGrid); }
- (double)trackDuration { return self.scene.trackDuration(); }
- (void)setTrackDuration:(double)trackDuration { self.scene.setDuration(trackDuration); }
- (double)trackBpm { return self.scene.tagBpm(); }
- (void)setTrackBpm:(double)trackBpm { self.scene.setTagBpm(trackBpm); }
- (double)playbackPosition { return self.scene.position(); }
- (void)setPlaybackPosition:(double)playbackPosition { self.scene.setPosition(playbackPosition); }
- (BOOL)isPlaying { return self.scene.isPlaying(); }
- (void)setPlaying:(BOOL)playing { self.scene.setPlaying(playing); }
- (BOOL)isAnalyzing { return self.scene.analyzing(); }
- (void)setAnalyzing:(BOOL)analyzing { self.scene.setAnalyzing(analyzing); }
- (double)zoomFactor { return self.scene.view().range().zoom; }
- (void)followLoopAt:(double)seconds { self.scene.mixer().check(seconds); }
- (double)displayedTimeFor:(double)seconds { return self.scene.mixer().displayedTimeFor(seconds); }
- (BOOL)ownSeekPendingFor:(double)time { return self.scene.mixer().ownSeekPending(time); }
- (void)positionChecksStopped { self.scene.mixer().checksStopped(); }
- (BOOL)designActive { return self.scene.designActive(); }
- (BOOL)designWaiting { return self.scene.designWaiting(); }
@end
