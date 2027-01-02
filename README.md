# Clear Dive

A voice agent for the Mac that lives in the notch. Click the notch and talk.

Say what you want done. Commands it knows run at once, on your Mac, without any AI:

| Say | What happens |
|---|---|
| "scroll down", "scroll up a bit", "page down", "go to the top" | It scrolls |
| "keep scrolling", "faster", "slower" | It scrolls until you say "stop" |
| "open Chrome", "go to Messages", "last app" | It opens or switches apps |
| "open YouTube", "go to Gmail" | It opens a well-known site, in the browser that is in front |
| "next tab", "new tab", "close tab", "tab three" | It changes tabs |
| "left half", "maximize the window", "minimize" | It moves the window in front |
| "show numbers", then "seven", "double click 12" or "right click 30" | It puts a number on everything that can be clicked, for what has no name, and clicks the one you say |
| "go back", "undo", "copy", "paste", "refresh the page", "zoom in" | What the words say |
| "press enter", "press command S" | It presses any key |
| "play", "pause", "volume forty", "a bit louder", "mute" | It changes what you hear |
| "take a screenshot", "lock the screen", "dark mode", "turn off the Wi-Fi", "put the Mac to sleep" | It does that |
| "turn the brightness down" | It changes the brightness of the screen |
| "stop" | It ends whatever is going on |

When you name something on the screen, as in "click Sign in" or "press the Save button", your Mac finds it and clicks it itself, half a second after your last word. It does that only when exactly one thing in view has that name. When three or more do, as with "click Reply" below a post, each gets a number, and you say which. A button that may send, pay or delete something is shown for 0.6 seconds first, like everything that cannot be taken back.

Everything else goes to an AI model, to Claude unless you choose another one: "open the comments of the top story", "search for B-trees and open the article", "fill this in: Sam Rivera, sam@example.com, Oakland, then save it". It looks at the window in front, and clicks and types with a cursor of its own while the notch says what it is doing. It also takes commands straight from the menu bar of an app, as in "export this as a PDF". Your pointer stays yours. When you click or type, it steps back, and it goes on once you pause.

It asks for no confirmation. "Stop", Escape or a click on the notch ends it at any moment. The microphone closes when you say "that's all" or click the notch again, after 30 seconds without a word, or after three sentences in a row that were not meant for it.

You can also call it. Move the pointer onto the notch and click the ear, and "Clear Dive, open the top story" works from across the room, in one breath. After that the microphone stays open for what you say next. While a film or music plays, every request needs the phrase, because films talk too. When you have called it that way, it says answers aloud: "Clear Dive, how long does it take to drive to Santa Cruz?" The voice runs on your Mac as well.

When you cannot talk, move the pointer onto the notch and press the keyboard beside "Click to talk". The icon next to it begins a dictation. The three dots open the menu: what was done today, the jobs and the settings. So do a right-click on the notch, the icon in the menu bar, and "show me your settings". "What can I say?" opens a page with examples. While the menu is open, you can say its lines: "model", "Opus 5.6", "back", "close". With the lid closed the microphone of a MacBook hears nothing, so a click offers the keyboard then, unless a headset or another microphone is connected.

It looks things up while it works. "Write Sam what the landlord wrote about the deposit": while Messages opens, a second Claude reads your mail, and then the answer goes in. It can read what you have connected at claude.ai (Granola, Gmail, Google Calendar and Google Drive), your documents, your projects with their notes, and the web. It cannot send or change anything there.

"Remind me tomorrow at nine to water the plants", "set a timer for ten minutes" and "add milk to my shopping list" go straight into Apple's Reminders, so they ring on your phone too. The first time, macOS asks whether Clear Dive may do that. After that "what are my reminders?" is answered at once too.

"What's the weather tomorrow?" and "how much is 100 euros in dollars?" take three seconds, because those come straight from their source: [weather data by Open-Meteo.com](https://open-meteo.com/) and [rates by Exchange Rate API](https://www.exchangerate-api.com). The one learns the name of the place, the other the currency, and nothing else.

It reads. "When is this assignment due, and what do I have to write?" gets its answer from the whole page or document, and not only from what is in view. That holds for Google Docs, Sheets and Slides too: "what's the total in this sheet?" counts every row, and "what does this presentation say about loops?" looks at every slide. "Write an outline for it into a new document" works as well. What you have selected it gets word for word: "make this shorter", "translate this into Vietnamese". "Read me question two" and "read this out loud" say it aloud, paragraph by paragraph, until the end or until you say "stop". A text in another language gets the voice that your Mac has for it.

It makes things too. "Make me a quiz game about the planets": Opus writes it in the background, and then it opens in your browser. "Add a timer to every question" changes it, and for ten minutes you need not explain it again. Everything made that way is in the folder "Clear Dive" in your home.

It knows what you tell it about yourself. "Remember that my mails are short" adds a line to a page about you, which goes along with every request. "About me" in the menu shows all of it. The trash can beside a line forgets it, and the pencil opens the page as a text. With "Claude Code knows it too", every new session of Claude Code reads it as well.

It knows what you worked on. "Which database does the shop use?" takes two seconds: while you still speak, your Mac searches the README and docs of the projects in which you use Claude Code, the notes that Claude Code has taken there, and [claude-mem](https://github.com/thedotmack/claude-mem) if you have it, and the few passages that fit go along with your words. "What did I finish yesterday?" is looked up in what you have committed.

It knows what is next. "What's my next meeting?" takes a second, and "join my next meeting" opens its link, because the coming week in your Google Calendar is read before you ask: when the app starts, when you unlock the Mac, and at most every 20 minutes while you use it. For that you need Google Calendar connected at claude.ai.

It knows your last meetings too, when Granola is connected there. "What did we decide in the last meeting?" takes two seconds, and "draft a task list for my team since the last meeting, in Word" nine, because the notes of the last month are read before you ask as well.

It learns your words. Spell a name once, or correct it, and it is understood from then on. "My words", under "Voice" in the menu, shows them. The trash can beside a word forgets it, and the pencil opens the list as a text.

With a Bluetooth headset on, it listens with the microphone of your Mac. That one is ready at once, and the headset keeps its full sound. Under "Voice" in the menu you can choose another one.

## Dictate

Say "start dictating", and your words are typed into the field that has the keyboard: a mail, a chat, a document, a prompt. Or in one go: "reply to Sam, and let me dictate".

- They appear half a second after you have said them, without "um" and without what you said twice. "At ten, no, eleven" becomes "at eleven".
- "New line", "new paragraph", "scratch that", "next field" and "press enter" do what they say, and "stop dictating" ends it. A new line never sends a message. "Send it" sends when you say just that, and "can you send it?" is text.
- What begins with "Clear Dive" is a request and no text: "Clear Dive, make the last sentence shorter". You can go on dictating meanwhile.
- Names from "My words" are found by their sound and spelled your way. When you put a name right by hand, it learns that too.

What you dictate stays on your Mac. The corrections are made by the model that comes with macOS, where Apple Intelligence is on.

## Work that goes on by itself

"Work on cheerio until there is a wordCount method, with tests." Clear Dive copies the project, finds out what has to be true in the end, and keeps a session of Claude Code at it until every check passes, also while you are away. It runs the checks itself. Then a session that has not done any of it looks for what is missing, and for the next part of a large wish.

- It finds the project by its name, among those in which you have used Claude Code.
- It begins with your project as it is, with what you have not committed yet, apart from files that look like keys. The result is a branch in your project. Nothing is pushed, and your files stay as they are until you say "put it in". Then what you had not committed is in git as well, and the notch names the files that are new there. When you have changed the same meanwhile, it brings both together first.
- The session and the checks work in a fence. They can read and change only the copy, and they reach no internet, no other app, no screen and no microphone.
- It runs on your Claude plan. For each day that is left of the week, a tenth of the plan stays for you. Once that is reached, it rests until the next day. It rests too when less than 5 GB are free on your Mac, or when the battery is below 20 %.
- While a job goes on, macOS opens Clear Dive again after a crash or a restart. The first time it says that an item was added to the background.
- Say more at any time, such as "tell cheerio to count numbers too". It is added to the same work.
- "How is it going" tells you how far it is. "Stop the job" lets it rest, and "go on with the job" takes it up again. A plain "stop" is only about what is in front of you. Under "Jobs" the menu shows its checks, what it assumed, and what nobody could check.
- It learns for the next job in the same project: how the tests are run there, and what not to try again. The second is a text file beside the jobs that you can change. The page "About me" goes to the session that writes the checks.

## Which model does it

You choose the model in the menu, or you just say it: "switch to Haiku", "use Opus". The next request goes to the new one.

- **Your Claude plan:** Sonnet 5.6 to start with, or Sonnet 5.5, Haiku 5.5, Opus 5.6 or Fable 5.2.
- **With a key:** the same models through the Claude API, three from OpenAI, and nearly everything that the providers below have. These cost what the provider asks, all keys together $10 a month at most: then the work stops before the next question. A click on "This month" changes that, to $50 at the very most. The answer that reaches the cap can go a little beyond it, and "about" stands before a sum that holds a guess.
- **On this Mac:** what Ollama and LM Studio have, as long as it can see pictures.

To plug in your own:

1. In the menu, open "Model" and press "Add a model".
2. Paste a key. Clear Dive sees whose it is, or asks you, and shows the models that the key can use. The quick one to begin with stands first.
3. Click one. It is tried with a small made-up screen, and you read how quick it is: "Works, 0.9 s for a step".
4. Switch on "May see my screen", or it works from the names of the buttons and fields alone. A model that cannot see pictures always does.
5. For a server of your own, press "Choose a provider" and "My own server". It has to speak OpenAI's chat completions, over https unless it runs on your Mac.

| Provider | Its keys begin with | Where you get one |
|---|---|---|
| OpenRouter | `sk-or-` | openrouter.ai/keys |
| Google Gemini | `AIza`, `AQ.` | aistudio.google.com/apikey |
| Groq | `gsk_` | console.groq.com/keys |
| Claude API | `sk-ant-` | platform.claude.com |
| OpenAI | `sk-proj-`, `sk-svcacct-` | platform.openai.com/api-keys |
| xAI | `xai-` | console.x.ai |
| Together | `tgp_v1_` | api.together.ai |
| Fireworks | `fw_` | app.fireworks.ai |
| Cerebras | `csk-` | cloud.cerebras.ai |
| Mistral, DeepSeek, Moonshot | nothing of their own, so you choose | console.mistral.ai, platform.deepseek.com, platform.kimi.ai |

When something takes thought, such as a scene in Blender or a page of writing, it asks a model in the background and goes on meanwhile with what is clear. On your Claude plan that is Opus 5.6, and otherwise the model that you have chosen. "For hard parts", on the same page, takes another one. Looking things up in your notes, calendar and meetings needs Claude Code and a model of your Claude plan.

## What leaves your Mac

- Your Mac turns speech into text itself. No sound leaves it, and none is kept, unless you turn on "Keep recordings for 3 days" under "Voice" in the menu. Then your sentences stay in a folder on this Mac for that long, so that you can check what was misheard.
- In a call, or while another app records, it listens for one request at a time: the microphone closes after each, and what you say to the others goes nowhere. Then it takes another click, or "Clear Dive". It never speaks into a call.
- While it listens for "Clear Dive", the microphone is on, and macOS shows its orange dot. Only the last two seconds are kept, in memory, and nothing leaves this Mac or is written down. It stops while the screen is locked.
- For a request that goes to a model, whoever runs that model gets your words, a picture of the screen, the names of the buttons, links and fields in the window in front with what the fields hold, the text that is selected, how full the battery and the disk are, the names of your apps and which are open, the words from "My words", and how your last jobs stand. When you ask about what is written there, the text of the whole page or document goes along too. That is Anthropic to start with, and nobody when the model runs on your Mac. A server that you add gets no picture, no selected text, no page, no open apps and no earlier answers until you allow it in the menu. A model that you pick for hard parts is asked only while it may see your screen. For a known command nobody gets anything.
- When you add a key, it goes to its provider and into the keychain of your Mac, and nowhere else. Most providers do not say what their models can do, so Clear Dive reads the public list of openrouter.ai then, without your key.
- For work that goes on by itself, Anthropic gets what the session reads in the copy of the project, as when you use Claude Code yourself.
- The page "About me" goes along with every request, to whoever runs the model, and so do your requests of the last hour with how they ended, so that you can say "and two days later?".
- What is looked up for you is read by Claude, whatever model you have chosen, and only on your Claude plan. With each such question it gets a list of your projects with their folders, what was committed there in the last week, and the titles of the notes that Claude Code has taken.
- Your calendars and the notes of your meetings are read by Claude too, by its smallest model. The events of the coming week and the notes of the last month stay in the memory of the app and are never written to disk. When you say something about a day or a meeting, or call one by its name, they go along with your words. The same goes for open reminders, once you have allowed those.
- When your words fit something in your projects, in the notes of Claude Code or in claude-mem, up to eight short passages of that go along too, only to a model that may see your screen. What looks like a key or a password is blacked out first, as well as rules can tell.
- What it did, with its answers, is written into a file on this Mac, so that the menu can show it, and is gone after two weeks.
- Password managers are cut out of the picture, and what is in a password field is never read.
- On your Claude plan it runs through the Claude Code that you have installed and signed in to. It never pays with an API key there, and it stops when the plan is used up, so it adds no cost.

## Build it

You need an Apple silicon Mac with macOS 26 or later, Xcode 27, and [Claude Code](https://claude.com/claude-code) for everything beyond the commands above.

```sh
./build.sh install
```

This builds the app, signs it with your Apple Development identity if you have one, puts it in Applications and opens it. You quit it from its menu.

The first time, it downloads two speech models (1.1 GB), and the notch opens and asks for three permissions: control of the Mac, the microphone and screen recording. "Open the list" opens the right one in System Settings, and a strip under that window says what to press and moves on by itself. On macOS 27.3 or later, control is under Privacy & Security, "System & App Protection Override": press +, choose Clear Dive, then "Override System Protections". Once the screen is allowed, macOS asks once more whether Clear Dive may "directly access your screen": press Allow.

`./check.sh` runs the tests.

## License

[MIT](LICENSE)
