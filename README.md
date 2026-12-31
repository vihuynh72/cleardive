# Clear Dive

A voice agent for the Mac that lives in the notch.

It is at the very start: today it shows itself in the notch and walks you through the three permissions it needs.

## Build it

You need an Apple silicon Mac with macOS 26 or later and Xcode 27.

```sh
./build.sh install
```

This builds the app, signs it with your Apple Development identity if you have one, puts it in Applications and opens it. Quit it from its menu bar icon.

The first time, the notch opens and lists three permissions: control of the Mac, the microphone and screen recording. On macOS 27.3 or later, control is under Privacy & Security, "System & App Protection Override": press +, choose Clear Dive, then "Override System Protections".

`./check.sh` runs the tests.

## License

[MIT](LICENSE)
