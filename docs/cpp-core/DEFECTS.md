# Defects found during the extraction

Each one is moved as it is, with a test that records it. Fixing is the user's decision.

| Component | Where | What happens | Recorded by |
|---|---|---|---|
| Effects DSP | `src/Core/BiquadFilter.cpp`, first-order lowpass and highpass | `a1` has the wrong sign on `cos(w0)`. At 1 kHz and 44.1 kHz the lowpass passes 0 Hz at 0.125 instead of 1, and the highpass passes the top of the band at 1.99 instead of 1 | `Tests/BiquadFilterTests.cpp` |
