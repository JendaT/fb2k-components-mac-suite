#pragma once

#include "spectrogram/WindowReader.h"

JL_COMPONENT_BEGIN(spectrogram)

// foobar2000's visualisation stream, for one panel.
std::unique_ptr<AudioSource> makeAudioSource();

JL_COMPONENT_END
