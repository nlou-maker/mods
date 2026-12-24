# MacEQ

An 8-band equalizer for Mac, with preamp, left/right balance and settings saved for each output device.

## Install

Needs Apple's command line tools and [BlackHole](https://existential.audio/blackhole/):

```bash
brew install blackhole-2ch
bash build.sh
```

Allow Microphone when asked: that is how the app receives audio from BlackHole. It does not record or store it.

## Things to know

- While it is on, your Mac's sound goes through BlackHole. If the app crashes and you hear nothing, pick your speakers again in the Sound menu.
- You may hear a brief gap now and then, because the two audio clocks drift.
