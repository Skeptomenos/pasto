# Checking Pasto on a Mac

Automated tests on a real Mac (macOS 27, Apple M5) already cover: reading and writing a private
pasteboard, the password and other-device filters, Vision text recognition, picture sizes and
thumbnails for PNG, JPEG, TIFF and PDF, link titles, the command line, the socket, and MCP over
standard input and HTTP. The steps below need the shared pasteboard, key presses or permission
prompts, so a person has to do them.

## Before you start

Quit the Swift Pasto app: both would record every copy. In one Terminal window, with a store of its
own so that your real history isn't involved:

```sh
cd core && blood build pasto.main -o ./pasto
mkdir -p /tmp/pasto-try && chmod 700 /tmp/pasto-try
export PASTO_SOCKET_PATH=/tmp/pasto-try/p.sock PASTO_STORE_PATH=/tmp/pasto-try/h.sqlite
unset PASTO_PASTEBOARD
./pasto daemon
```

Set the same two variables in a second window and run the commands below there. Stop the daemon with
Ctrl+C, and delete `/tmp/pasto-try` at the end: it holds what you copied.

## Capture

| Do this | Expect from `./pasto list` |
| --- | --- |
| Start the daemon with something already copied | It isn't listed |
| Copy a word in TextEdit | A text item from TextEdit within a second |
| Copy the same word again | Still one item, at the top |
| Copy formatted text in Safari | `./pasto get 1` prints the text alone; `./pasto --json get 1` lists HTML or RTF |
| Copy two files in Finder | One file item with both paths, not a picture of their icons |
| Press ⌃⇧⌘4 and select some text on screen | An image; seconds later `./pasto get 1 --ocr` prints the words |
| Copy a HEIC photo in Preview or Photos | An image, the right way up, with its size |
| Copy a web address | A link; seconds later `./pasto --json get 1` has `linkTitle` |
| Copy a password in 1Password or Passwords | Nothing new |
| Copy on an iPhone signed in to the same account | Nothing new |
| Switch apps, then copy in the second one | `sourceAppName` is the second app |
| Run `./pasto pause`, copy, then `./pasto resume` | Nothing new, also after resuming |

## Copying and pasting

| Do this | Expect |
| --- | --- |
| `./pasto copy 2`, then ⌘V in TextEdit | The item, with its formatting; it moved to the top and wasn't added twice |
| `./pasto copy 2 --plain`, then ⌘V | No formatting |
| Copy an image item, then ⌘V in Preview (⌘N) and in Mail | The picture |
| Copy a file item, then ⌘V in a Finder window | The files |
| `./pasto paste` without Accessibility permission | An error naming System Settings → Privacy & Security → Accessibility, and the item on the clipboard. No prompt appears |
| Allow the program that started the daemon (Terminal, here) in that list, then `sleep 3; ./pasto paste` and click into TextEdit | The item is typed once |
| `./pasto paste 1 --app TextEdit` from Terminal | TextEdit comes to the front and gets the item |
| The same with TextEdit hidden, minimised, and on another Space | It still arrives in TextEdit, and never in Terminal |
| `./pasto paste` with a non-Latin or Dvorak keyboard layout | See below |

The shortcut is sent as the key in the V position of a US keyboard, like the Swift app. On a layout
where that key isn't V, some apps may not paste.

## Beside the Swift app

| Do this | Expect |
| --- | --- |
| Start the Swift app, then `./pasto daemon` with the variables above | A message that port 19845 is in use; everything else works, and the Swift app still answers on it |
| Unset `PASTO_SOCKET_PATH`, then `./pasto daemon` | It refuses to start and asks you to quit the Pasto app, whose socket still works |
| Copy with both running | One item in each, and neither records what the other writes |
| `./pasto import-legacy` | The old items, Pinboards and dates; the Swift app still opens its own history |

## Over a day

- Sleep and wake the Mac, then copy: it's captured.
- `ps -o rss,time -p $(pgrep -f "pasto daemon")`: memory settles, and an idle hour costs seconds of
  processor time. The pasteboard is checked twice a second.
- Turn on `soundEffectsEnabled`: each capture plays Tink.
