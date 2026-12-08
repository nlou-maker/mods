# ribbon (pill edition)

A slim band above your Claude Code prompt, split in two halves:

- **Left: Usage.** How much of your 5-hour window you've used, as a gray rounded pill, with when it resets underneath, for example `5H (Resets in 1:10)`.
- **Right: Context.** How much of this chat's memory is left, as a rounded pill. It's **red while the prompt cache is warm** and **blue once it's cold**, with a rounded WARM or COLD box and the minutes left (or how long it's been idle) underneath.

Anything that drops under 15% left turns red. The pills stretch to fill their half of the band. In a terminal you get the same facts as plain text.

It costs nothing to run: it reads Claude Code's own numbers and draws them, and never calls a model.

## Credit

This is a modified version of **[ribbon](https://github.com/robonuggets/ribbon) by Jay E / [RoboNuggets](https://robonuggets.com)**, shared under its MIT license (see [LICENSE](./LICENSE)). It is not an official RoboNuggets release. If you want the original look, with 7-day and 5-hour usage, the cache card and its cost estimates, install theirs.

### What changed from the original

- Shows the 5-hour window only, as **used** rather than left, with the reset time in parentheses.
- Usage and Context each get a rounded pill that fills its half of the band; the band is split 50-50 with a thin divider.
- The label and percent (for example `Context 85%`) always stay on one line with the bar; the bar shrinks instead.
- Context is colored by the cache: red while warm, blue while cold. The WARM/COLD box is a rounded drawing.
- Removed: the 7-day figure, the Show/Hide cache card, the next-message cost, the Robo icon, and the band's own square background (so it sits on the app's rounded box).

## Install

```
claude plugin install ribbon --marketplace nlou-maker/mods
```

Start a new session, or run `/reload-plugins`.

## Remove

```
claude plugin uninstall ribbon
```

## Develop

```
claude --plugin-dir ./ribbon
claude plugin test ./ribbon
```
