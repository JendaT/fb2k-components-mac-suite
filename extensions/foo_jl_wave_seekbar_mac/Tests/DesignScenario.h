//
//  DesignScenario.h
//  foo_wave_seekbar_mac
//
//  A seekbar with a GPU design, for SeekbarControllerTests, which includes it
//  in the middle: what the design's view is told, what is asked of the
//  service, and when Classic is drawn. Recorded in designs.txt.
//

FeaturesOfTrack features(double bpm, bool whole = true) {
    auto f = std::make_shared<jl::wave_seekbar::TrackFeatures>();
    f->bpm = bpm;
    if (!whole) return f;
    using namespace jl::wave_seekbar;
    f->duration = 60.0;
    f->fineCount = 2;
    f->track.resize(kTrackRows * kTrackColumns * 4);
    f->spec.resize(kSpecBands * kTrackColumns);
    f->chroma.resize(kChromaBands * kTrackColumns);
    f->ssm.resize(kSsmSize * kSsmSize);
    f->fineFeat.resize(8);
    f->fineSpec.resize(2 * kFineBands);
    f->segments.resize(kMaxSegments * 4);
    return f;
}

void noteDesign(Panel &p, const std::string &what) {
    turn();
    WaveformSeekbarView *v = p.c.waveformView;
    note("%s: %s%s, wanted %d, asked every %g s", what.c_str(), v.designActive ? "design" : "Classic", v.designWaiting ? ", waiting" : "",
         (int)g_featuresWanted, checksEvery());
    p.step(what);
}

void chooseDesign(int category, int number) {
    store("foo_wave_seekbar.render_category", category);
    if (category == 7) store("foo_wave_seekbar.render_design_Cosmos", number);
    settingsChanged();
}

NSEvent *mouseAt(CGFloat x, CGFloat y) {
    return [NSEvent mouseEventWithType:NSEventTypeLeftMouseDown location:NSMakePoint(x, y) modifierFlags:0 timestamp:0 windowNumber:0 context:nil
                           eventNumber:0 clickCount:1 pressure:1];
}

void designs() {
    const auto one = newTrack(kOne, 60.0, "128"), two = newTrack(kTwo, 90.5, nullptr);
    const WaveformData a = waveform(60.0), b = waveform(90.5);
    const auto detail = std::make_shared<const WaveformDetail>();

    fresh("a design from the start");
    store("foo_wave_seekbar.render_category", 7);
    store(config::kKeyGlassBackground, 1);
    store(config::kKeyZoomDetail, 1);
    store(config::kKeyLevelScale, 1);
    store(config::kKeyTimeRuler, 1);
    @autoreleasepool {
        Panel p;
        p.open();
        noteDesign(p, "appeared, nothing plays");
        [p.c.waveformView mouseEntered:mouseAt(40, 50)];
        g_player.track = one;
        g_player.playing = true;
        events().newTrack(one);
        noteDesign(p, "new track");
        deliver(one, &a);
        noteDesign(p, "its waveform, without features");
        deliverDetail(one, detail);
        noteDesign(p, "fine detail");
        deliverFeatures(two, features(99));
        noteDesign(p, "another track's features");
        deliverFeatures(one, features(128));
        noteDesign(p, "its features");
        deliverDetail(one, detail);
        noteDesign(p, "fine detail once more");
        deliverFeatures(one, nullptr);
        noteDesign(p, "a failure afterwards");
        g_player.position = 10.0;
        p.check("a check");
        g_now += 0.05;
        g_player.position = 10.05;
        p.check("the next");
        g_covered = true;
        g_player.position = 11.0;
        p.check("covered");
        [[NSNotificationCenter defaultCenter] postNotificationName:NSWindowDidChangeOcclusionStateNotification object:p.window];
        noteDesign(p, "still covered");
        g_covered = false;
        [[NSNotificationCenter defaultCenter] postNotificationName:NSWindowDidChangeOcclusionStateNotification object:p.window];
        noteDesign(p, "uncovered");
        g_now += 0.5;
        [p.c.waveformView mouseDown:mouseAt(250, 50)];
        noteDesign(p, "a click");
        [p.c.waveformView mouseDragged:mouseAt(300, 50)];
        [p.c.waveformView mouseUp:mouseAt(300, 50)];
        events().seek(36.0);
        noteDesign(p, "a drag and foobar2000's word on it");
        events().seek(5.0);
        noteDesign(p, "a seek by others");
        [p.c.waveformView mouseMoved:mouseAt(60, 70)];
        [p.c.waveformView mouseExited:mouseAt(600, 70)];
        noteDesign(p, "the mouse left");
        g_now += 2.0;
        g_player.position = 7.0;
        g_player.paused = true;
        events().pause(true);
        noteDesign(p, "paused");
        g_now += 3.0;
        events().seek(8.0);
        noteDesign(p, "a seek while paused");
        g_player.paused = false;
        events().pause(false);
        noteDesign(p, "goes on");

        store("foo_wave_seekbar.render_param.moon.tilt", 33250000);
        store("foo_wave_seekbar.render_param.moon.glow", 7000000);
        designParamsChanged();
        noteDesign(p, "params");
        store("foo_wave_seekbar.render_quality", 1);
        settingsChanged();
        noteDesign(p, "normal quality");
        store(config::kKeyWaveColorLight, 0xFF102030);
        store(config::kKeyWaveColorDark, 0xFF102030);
        settingsChanged();
        noteDesign(p, "another colour");
        store(config::kKeyTimeRuler, 0);
        settingsChanged();
        noteDesign(p, "without the ruler");
        p.c.view.frame = NSMakeRect(10, 5, 400, 80);
        [p.c viewDidLayout];
        noteDesign(p, "another size");
        store(config::kKeyCursorTime, 1);
        settingsChanged();
        noteDesign(p, "with the time chip");
        store(config::kKeyCursorTime, 0);
        store(config::kKeyControlsMode, config::ControlsMixer);
        settingsChanged();
        noteDesign(p, "with the mixer");
        store(config::kKeyControlsMode, config::ControlsNone);
        g_grids.states["One.flac"] = jl_beatgrid::ready;
        settingsChanged();
        noteDesign(p, "a beat grid");
        g_grids.bpm = 64;
        g_grids.tell(one);
        noteDesign(p, "another one");
        store(config::kKeyPhraseMarkers, 1);
        settingsChanged();
        noteDesign(p, "with markers");

        chooseDesign(7, 24);
        noteDesign(p, "another design");
        designParamsChanged();
        chooseDesign(1, 0);
        noteDesign(p, "one that listens");
        note("audio %d", fakedesigns::audio);
        chooseDesign(0, 0);
        noteDesign(p, "Classic");
        note("audio %d", fakedesigns::audio);
        designParamsChanged();
        deliverFeatures(one, features(1));
        noteDesign(p, "features for nobody");
        chooseDesign(7, 21);
        noteDesign(p, "the design again");
        deliverFeatures(one, features(130));
        noteDesign(p, "its features");
        [p.c viewWillDisappear];
        noteDesign(p, "hidden");
        g_player.position = 20.0;
        [p.c viewDidAppear];
        noteDesign(p, "shown again");

        events().stop(true);
        noteDesign(p, "the next track is being opened");
        events().newTrack(two);
        noteDesign(p, "the next track");
        deliver(two, &b);
        deliverFeatures(two, nullptr);
        noteDesign(p, "it has no features");
        events().stop(true);
        events().newTrack(one);
        deliver(one, &a);
        turn();
        deliverFeatures(one, features(5, false));
        noteDesign(p, "incomplete ones");
        events().newTrack(one);
        turn();
        deliver(one, nullptr);
        noteDesign(p, "a track that can't be read");
        fireAfter(10.0);
        noteDesign(p, "ten seconds later");
        events().newTrack(one);
        turn();
        deliverFeatures(one, features(128));
        deliver(one, nullptr);
        noteDesign(p, "only its features came");
        events().stop(true);
        turn();
        fireAfter(1.0);
        noteDesign(p, "no next track after a second");
        events().newTrack(one);
        noteDesign(p, "but later");
        g_player.playing = false;
        events().stop(false);
        noteDesign(p, "stop");
        fireAfter(10.0);
        noteDesign(p, "ten seconds later");
    }

    fresh("a design that can't be drawn");
    store("foo_wave_seekbar.render_category", 7);
    store("foo_wave_seekbar.render_design_Cosmos", 24);
    @autoreleasepool {
        Panel p;
        p.open();
        events().newTrack(one);
        turn();
        deliver(one, &a);
        deliverFeatures(one, features(128));
        noteDesign(p, "drawn");
        GpuWaveView *view = nil;
        for (NSView *v in p.c.view.subviews) if ([v isKindOfClass:GpuWaveView.class]) view = (GpuWaveView *)v;
        note("the view is below: %d", view && p.c.view.subviews.firstObject == view);
        view.onFailure(@"no luck");
        noteDesign(p, "it fails");
        settingsChanged();
        noteDesign(p, "settings");
        chooseDesign(0, 0);
        chooseDesign(7, 24);
        noteDesign(p, "chosen anew");
        chooseDesign(7, 777);
        noteDesign(p, "an unknown number");
        fakedesigns::noGpu = true;
        chooseDesign(7, 24);
        noteDesign(p, "without a GPU");
        settingsChanged();
        noteDesign(p, "settings");
        fakedesigns::noGpu = false;
        chooseDesign(0, 0);
        chooseDesign(1, 0);
        noteDesign(p, "one that listens");
        events().quit();
        noteDesign(p, "foobar2000 quits");
        events().stop(false);
        settingsChanged();
        noteDesign(p, "stop");
    }
    note("audio %d, listeners: %zu", fakedesigns::audio, featuresListeners());
}
