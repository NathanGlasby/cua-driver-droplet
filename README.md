<img src="Assets/icon.svg" width="64" height="64" alt="">

# Cua Driver for Droppy

A [Droppy](https://getdroppy.app) droplet for [cua-driver](https://github.com/trycua/cua), the tool coding agents use to work in Mac apps. It shows which app an agent is in, tells you whether that app is behind your windows or in front of you, and stops every agent with one press.

![The notch while an agent opens an app, works behind your windows, and works in front of you](Assets/notch.png)

## Behind you or in front of you

Agents mostly work in the background: they open an app behind your windows and click around in there while you do something else. Sometimes they take the front. The notch keeps those apart.

- While an agent opens an app, you see its icon and "Opening".
- While the agent works behind your windows, you see the app's icon and two layers with the lower one filled.
- When the app is in front of you, the notch says "In front" in orange. Orange never means anything else here.

When an app comes to the front by itself, a card says so and has a button that stops every agent. An app that opens in the background gets a smaller card without buttons, gone after three seconds. The same app won't get another card within a minute, and you can turn off either kind in Settings.

![The card for an app that opened in the background, and the one for an app that came to the front](Assets/cards.png)

Switching apps yourself doesn't set off a card. The droplet checks how long ago somebody used the keyboard, mouse or trackpad, and if that was you, it stays quiet.

## On the shelf

The widget names the app the agents are in, and with more than one agent it lists who is working and who is idle. If there is room, it also shows what happened lately, such as "Safari came to the front".

![The shelf widget with one agent in front, and with four agents](Assets/widget.png)

There is also a Command Center tile, and Thunderstorm finds "Stop every agent" and the agents by name.

## Stopping agents

Press the stop button on the widget or the card, use the Command Center tile, or press ⌃⌥⌘Esc in any app. You can change the shortcut on Droppy's Shortcuts page.

cua-driver then refuses every agent, including new ones, until you press "Let back in". That button restarts the driver. The droplet asks the driver whether the block took hold before it says "stopped", and if it can't confirm that, it tells you agents may still be working.

It stops all of them because cua-driver 0.85 has no working way to stop just one: it accepts the request and the agent carries on.

Scripts can open `droppy://droplet/cuadriver/stop`. Any web page can open a link too, so by default a link only asks you. Turn on "Links can stop agents" in Settings to have it stop them right away.

## What it can't see

- Agents that run cua-driver inside their own process never reach the shared driver, so they don't show up and can't be stopped from here. That's the case when an agent's MCP command is `cua-driver mcp` with `--foreground` or `--direct`. Plain `cua-driver mcp` works.
- The driver doesn't say which agent is in which app. With several agents working, the widget says "One of 3 agents" and leaves it at that.
- When an app comes forward while you're typing, it can be hard to say who did it. The droplet only shows a card if an agent works in that app and you haven't just pressed a shortcut, as you would for Spotlight. The notch says "In front" either way.

## Privacy

Nothing leaves your Mac. The droplet asks the local driver for agent names and timings. From macOS it reads which apps open, quit and come to the front, the stacking order of windows, and how long ago there was input. It doesn't read window titles, window contents or what you type, and it needs no macOS permissions of its own. The list of recent events is kept in memory and gone when Droppy quits.

## Install

You need Droppy 17 or later and [cua-driver](https://github.com/trycua/cua) on the same Mac. The droplet is tested with cua-driver 0.85.

1. Download the zip from the [latest release](https://github.com/NathanGlasby/cua-driver-droplet/releases/latest) and unzip it.
2. In Droppy, open Settings, Store, Local droplets, add `Cuadriver.droplet` and approve it.

Droppy asks you to approve a local build again each time it opens. [Droppy Playground](https://getdroppy.app/download/playground) runs it without asking.
