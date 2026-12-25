# How CenterFrame was built

I am not a programmer. I had a MacBook, a monitor that felt too wide, and an idea: put a frame the size of the laptop screen in the middle and use the rest as storage. AI agents (Claude, by Anthropic) wrote all of the code. This page is about what it took to get from there to an app I use myself.

## The first version was a mess

The first version grew for about ten days. Every idea became a feature: widgets, custom layouts, dead zones, mini windows. Each one worked in a demo. Together they got in each other's way, and nobody, neither me nor the agents, could say what the app was supposed to be.

So I started again from one sentence: *a MacBook-sized frame in the middle, and a place to put everything else.* Whatever did not serve it was deleted.

## Three documents hold it together

An agent forgets everything between sessions. What it needs to know has to be written down where the next one will read it.

- **[SPEC.md](SPEC.md)** says what the app does. Not in the spec means out of scope.
- **[DECISIONS.md](DECISIONS.md)** says why. Ten rules, for example D7: no window is ever lost.
- **[MACOS.md](MACOS.md)** says how macOS really behaves. It has 160 numbered notes on windows, desktops and the Accessibility API, nearly all marked as measured, observed or assumed. Much of it I have not found documented anywhere else. If you build window tools, this file may be more useful to you than the app.

## "Tests are green" is not proof

There are more than 500 automated tests, and they cover the geometry and the rules. They cannot tell you that a window jumps by 40 pixels at the end of an animation, or that a tab does nothing over a full-screen app. Again and again something was reported as finished, and I found the bug within a minute of using it.

What helped:

- "Built", "installed" and "checked on the device" are reported separately.
- The agent that wrote a change should not be the one that reviews it. Every larger step goes to a second one.
- Every surprise from the device goes into MACOS.md, so it is only a surprise once.

## What I did

I said what it should feel like, tried every version, said what was wrong, and turned things down. The agents are fast at building. Knowing what the thing should be, and noticing when it isn't, stayed my job.

## Limits

It has been used by one person on one Mac, mostly without the monitor lately. The code has not been audited by a professional Mac developer. If you are one and something makes you wince, please [open an issue](../../../issues).
