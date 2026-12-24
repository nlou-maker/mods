# Edges

A small Mac menu bar app that turns the edges of the built-in trackpad into controls.

| Gesture | Action |
| --- | --- |
| Top edge, one finger left/right | Screen brightness |
| Right edge, up/down | Volume |
| Left edge, up/down | Zoom the front app (Command plus / minus) |
| Bottom edge, left/right | Keyboard light |
| Upper right corner, double-tap | Mute / unmute |
| Bottom right corner, double-tap | Play / pause |

## Install

Needs Apple's command line tools. In this folder, run:

```
bash "Install Edges.command"
```

Then switch Edges on in System Settings > Privacy & Security > Accessibility. Each rebuild resets that switch.

## Things to know

- Built and used on a MacBook Air M2 with macOS 27.2.1.
- It relies on private macOS interfaces, so a macOS update could break it.
- The code also has a two-finger top-edge slide for the keyboard light, which has not worked reliably.
- Quit any other app that uses the trackpad edges while Edges runs.
