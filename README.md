# Clear Dive

A voice agent for the Mac that lives in the notch.

It is at the very start: today it shows itself in the notch and does nothing else.

## Build it

You need an Apple silicon Mac with macOS 26 or later and Xcode 27.

```sh
./build.sh install
```

This builds the app, signs it with your Apple Development identity if you have one, puts it in Applications and opens it. Move the pointer to the notch to see it. Quit it from its menu bar icon.

`./check.sh` runs the tests.

## License

[MIT](LICENSE)
