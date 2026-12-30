# Design Rules

How GarlicTransfer looks and behaves. New pages and windows follow these rules, so the app stays one app.

The words have [their own list](Word%20List.md). The numbers and colours below are in the code in [`App/Rules.swift`](../App/Rules.swift), and every page takes them from there.

## The Main Ideas

1. **One way for each thing.** The same job looks the same and has the same name everywhere.
2. **Say what happens, nothing more.** Plain words, no small talk, no technical terms outside the log.
3. **Nothing is lost by surprise.** Before something is replaced or deleted, the app says what goes and what stays.
4. **Few menus.** What is used every day is a button. The rest is in one menu, sorted by how often it is needed.
5. **Quiet by default.** The app does little by itself, to save battery, data and room.

## Colours

A colour always has a meaning. Nothing is coloured only to look nice.

| Colour | Means | Dark | Light |
|---|---|---|---|
| Gold | The main button, and what is picked, edited or shared | `#E6BE63` | `#8F6300` |
| Orange | Needs your attention, also in the log | `#FFB04D` | `#A34F00` |
| Red | Deletes or loses something, Stop, Disconnect from PS5, points below zero | `#FF6961` | `#C0281E` |
| Green | Done | `#5BD67A` | `#1D7A36` |

- Red buttons are `#B0453B` with white words.
- Gold is the accent of the standard theme, Golden Garlic. Another theme brings its own accent, which then takes the place of gold. Orange, red and green stay the same in every theme.
- Light pages use the darker colours, because small words in the bright ones are hard to read there.
- Words on a filled button are black or white, whichever is easier to read.
- Colour is never the only sign. A check mark, a triangle or a word says the same.

### Themes

| Theme | Page | Cards | Accent |
|---|---|---|---|
| Golden Garlic (standard) | `#131417` | `#1B1D21` | `#E6BE63` |
| Garlic Classic | `#0B0F14` | `#161D27` | `#4A90D9` |
| Spicy Garlic | `#0A1117` | `#16242E` | `#AD5260` |
| Chill Onion | `#101316` | `#1B2328` | `#64D2E0` |
| Evil Onion | `#17101E` | `#281B34` | `#C28AFF` |
| Green Onion | `#101811` | `#18291D` | `#8ADE72` |
| Onion (light) | `#FAFAFA` | `#F0F3F7` | `#246CA8` |
| Neon Green | `#000000` | `#101410` | `#39FF14` |

## Sizes

| Corners | Size |
|---|---|
| Covers and small fields | 9 |
| Rows and answers | 14 |
| Cards and windows | 22 |
| Buttons | Always fully round |

| Button height | Size |
|---|---|
| Inside a row | 36 |
| Normal | 46 |
| Main button of a window | 50 |

Everything that can be tapped is at least about 44 high, even when it looks smaller.

## Buttons

- **Filled in gold:** the one step the window is about. There is only one.
- **Soft:** other steps, such as Hide.
- **Words only:** small steps, such as Later or Change.
- **Red:** see Colours.
- The main button is at the bottom right and takes the room that is left. Stop or Cancel is on its left.
- A button that cannot be used yet is grey, and a line nearby says why.

## Windows

| Window | Size |
|---|---|
| All windows | 580 × 600 |
| Pick Your Games, Backup / Restore, Upload to PS5 | 860 × 760 |

- The title is at the top left and the X at the top right.
- Closing a window never stops a job. The bar at the bottom brings it back.
- Notes that should be read first have an orange triangle and stand above the buttons.
- iPadOS 17 chooses the size of a window by itself. The sizes above need iPadOS 18 or newer.

### Questions

- Questions are always asked in the app's own window, never in one of the system.
- **One answer:** two buttons side by side, Cancel and what it does. The explanation is text above them. The button is red when something is deleted or lost, and gold otherwise.
- **Several answers:** one row for each, with a line below it that says what it does. Cancel is at the bottom.
- The button has the name of the action, such as Delete or Restore. It never says Yes.
- **Only to know:** a single OK.

### Long Jobs

- A job shows its steps in a window with a red **Stop** and **Hide**.
- Stop deletes only what is unfinished. The window says so.
- The bar at the bottom shows what runs, how far it is, and Stop with the name of the job.
- Every transfer has the same line in its window, in the bar and in Activity: size, speed and time left.

### Steps and Details

Every window that lists steps uses the same signs:

| Sign | Means |
|---|---|
| Green check mark | Done |
| Gold dot | Running now |
| Grey dot | Still to come |
| Orange triangle | Something went wrong |

- The running step is a dot, not a spinner. A small spinner is only for short checks.
- **Details** opens a list in plain words, with how long each step took.
- Technical lines are only in Copy Log, Share Log and the log page.

## Lists

- The list of games only shows games. The saves and their files are on the page of the game.
- The page of a game has two panels: saves on the left, files on the right. In a narrow window, one comes after the other.
- **Dates open and close with a tap.** The newest is open, and several can be open at once. A closed date shows where it is from, how many saves it has and what is edited. A search opens every date with a match.
- **Long lists of the same kind are a tree.** Tapping one opens it and closes the other. One is picked, and one set of buttons is at the bottom, such as in Import from Cloud.
- Ticking a save ticks all its files. Selecting a closed date takes all its saves.
- Deleting is always the last line of a menu, in red and set apart.

## Activity and Log

- Activity hangs below the clock at the top and lists what is running, waiting and finished.
- The log is a full page in plain words, with the technical details below. Its titles sort it.

## Everybody Can Use It

- Every symbol button has a name for VoiceOver. Pictures that only decorate are skipped.
- A row is read as one sentence, not as five pieces.
- Whatever opens and closes says whether it is open or closed.
- The text size can be changed, and rows grow with it.
- Every page also works in half a screen.

## Checking the Rules

[`rules_check.py`](https://github.com/Moolynx/GarlicTransfer-Tests/blob/main/tools/scripts/rules_check.py) finds colours, corners, buttons, questions and words that do not keep to the rules. Run it in the folder of the app.
