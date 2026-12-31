# Clear Dive

A voice agent for the Mac that lives in the notch. Click the notch and talk.

It is at the start. Today it knows the commands below and nothing else. No AI service is involved: your Mac turns your speech into text itself, and nothing you say leaves it.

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

You can also stop it by pressing Escape or by using your mouse or keyboard. The microphone closes when you click the notch again, or after 30 seconds without a word.

## Build it

You need an Apple silicon Mac with macOS 26 or later and Xcode 27.

```sh
./build.sh install
```

This builds the app, signs it with your Apple Development identity if you have one, puts it in Applications and opens it. Quit it from its menu bar icon.

The first time, it downloads the speech model (about 600 MB), and the notch opens and lists three permissions: control of the Mac, the microphone and screen recording. On macOS 27.3 or later, control is under Privacy & Security, "System & App Protection Override": press +, choose Clear Dive, then "Override System Protections".

`./check.sh` runs the tests.

## License

[MIT](LICENSE)
