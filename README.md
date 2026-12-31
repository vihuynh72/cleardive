# Clear Dive

A voice agent for the Mac that lives in the notch. Click the notch and talk.

Say what you want done. Commands it knows run at once, on your Mac, without any AI:

| Say | What happens |
|---|---|
| "scroll down", "scroll up a bit", "page down", "go to the top" | It scrolls |
| "keep scrolling", "faster", "slower" | It scrolls until you say "stop" |
| "open Chrome", "go to Messages", "last app" | It opens or switches apps |
| "next tab", "new tab", "close tab", "tab three" | It changes tabs |
| "go back", "go forward", "undo", "redo" | What the words say |
| "press enter", "press command S" | It presses any key |
| "play", "pause", "volume forty", "mute" | It changes what you hear |
| "stop" | It ends whatever is going on |

Everything else goes to Claude: "open the comments of the top story", "search for B-trees and open the article", "fill this in: Sam Rivera, sam@example.com, Oakland, then save it". It looks at the window in front, and clicks and types with a cursor of its own while the notch says what it is doing. Your pointer stays yours. When you click or type, it steps back, and it goes on once you pause.

It asks for no confirmation. "Stop", Escape or a click on the notch ends it at any moment. The microphone closes when you click the notch again, or after 30 seconds without a word.

## What leaves your Mac

- Your Mac turns speech into text itself. No sound leaves it, and none is kept, unless you turn on "Keep recordings for 3 days" in the menu. Then your sentences stay in a folder on this Mac for that long, so that you can check what was misheard.
- For a request that goes to Claude, Anthropic gets your words, a picture of the screen, and the names of the buttons, links and fields in the window in front with what the fields hold. For a known command nobody gets anything.
- Password managers are cut out of the picture, and what is in a password field is never read.
- Claude runs through the Claude Code that you have installed and signed in to, on your own plan. Clear Dive uses no API key and stops when the plan is used up, so it adds no cost.

## Build it

You need an Apple silicon Mac with macOS 26 or later, Xcode 27, and [Claude Code](https://claude.com/claude-code) for everything beyond the commands above.

```sh
./build.sh install
```

This builds the app, signs it with your Apple Development identity if you have one, puts it in Applications and opens it. Quit it from its menu bar icon.

The first time, it downloads two speech models (1.1 GB), and the notch opens and lists three permissions: control of the Mac, the microphone and screen recording. On macOS 27.3 or later, control is under Privacy & Security, "System & App Protection Override": press +, choose Clear Dive, then "Override System Protections".

`./check.sh` runs the tests.

## License

[MIT](LICENSE)
