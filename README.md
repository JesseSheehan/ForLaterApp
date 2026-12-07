# For Later

**Screenshot it now. Deal with it later.**

For Later is an iPhone app for everything you mean to come back to: a job to apply for, concert tickets to buy, a recipe to try, a video to watch. Share a screenshot or link to For Later, and Apple's on-device AI turns it into a reminder card. At the check-in times you choose, For Later reminds you to clear your desk.

The AI runs entirely on your iPhone. There are no accounts and no For Later servers, and your items sync through your own iCloud.

<p align="center">
  <img src="docs/screenshots/share-sheet.png" width="200" alt="Sharing a post to For Later: the card opens and the AI starts reading the screenshot">
  <img src="docs/screenshots/today-summary.png" width="200" alt="The Today card: an AI summary and to-do list for everything on your desk">
  <img src="docs/screenshots/apply-to-job.png" width="200" alt="A job listing screenshot turned into an 'Apply to Associate Product Manager at TalentHop' card">
  <img src="docs/screenshots/concert-tickets.png" width="200" alt="An overdue concert card, highlighted in red, with its due date and reminder">
</p>

## What it can do

### Save anything from the share sheet
- Share a **screenshot, photo, web page, or post** from Instagram, TikTok, YouTube, X, Reddit and more. The card opens right away and shows "Reading your screenshot…" while the AI fills it in (first screenshot above). Nothing is lost if you close it early.
- You can also add one yourself with **+**, picking a photo from your library.
- Each For Later remembers **where it came from**: a screenshot, a photo, a website, a social media app or a video site.

### AI that fills in the card for you
- Apple's on-device AI **reads the image**: text, links, dates, and what's in the photo.
- It writes a **title that says what to do**, using context clues: "Apply to Associate Product Manager at TalentHop", "Chicken Tikka Masala Recipe", "Watch … on YouTube".
- It picks the **category** and adds short **notes**.
- For events it finds the **date and time**, choosing the show closest to your hometown or current city.
- For links without a picture, like Instagram posts, it fetches the **public preview** (image, author and caption) to work from.
- **You choose how much AI to use:** Manual, text recognition only, or on-device AI (the default). Nothing is sent to a server.

### A desk you clear
- Cards you **swipe through**, or a **list**, sorted by newest, oldest, A–Z or Z–A.
- **Category tabs:** Events, Content, Other and your own, like Jobs or Recipes. Reorder, rename or delete them.
- **Due dates for events:** presets from 1 hour to 1 year, or a custom date. Overdue cards turn **red** and give a little shake.
- **Done** sends a card flying into the **Archive**. You can **revive** it later, and revived cards show in purple.
- **Confetti** when your desk is clear.

### Today summary and to-do list
- A **Today card** pinned to the left of your desk. On-device AI sums up what needs attention and builds a **to-do list**. Check items off right there.
- **Every category tab has its own summary**, like a to-do list for just your jobs.
- **Coming up:** due dates plus, if you turn it on, events from your **calendar**. That includes Apple, Google or Outlook accounts added to your iPhone.
- **Your instructions:** tell the AI what to prioritize, in up to 1,000 characters.
- **Choose when it updates:** at check-in times, at custom times, when new items arrive (from any category or ones you pick), or turn it off.

### Reminders that fit your routine
- **Daily check-in times**, from 1 to 12 a day, though one is best. You're only notified when something is waiting.
- **Notifications say what to do:** "You need to apply to some jobs, buy ROAR tickets, and more."
- **Weekly check-ins** for things that don't need a daily nudge, like recipes. You can also choose **no reminder** for an item.
- **Each category gets a default reminder**, so new recipes can go straight to weekly.
- **Add to Calendar** for events, using Apple's New Event screen.

### Privacy first
- On-device AI only. Your location is optional and city-level, and a hometown works without GPS.
- Choose how long archived screenshots are kept, from "delete right away" to forever (30 days by default).

## Project layout

| Folder | What's in it |
| --- | --- |
| `ForLater/` | The iPhone app: desk, Today card, settings, onboarding, archive |
| `ForLaterShare/` | The share extension that receives screenshots and links |
| `Shared/` | Code used by both: data model, iCloud store, AI analyzer, notifications, the For Later card |
| `Config/` | Info.plist additions and entitlements |
| `docs/screenshots/` | Screenshots used in this README |

Built with SwiftUI, SwiftData with CloudKit, Apple's Foundation Models (on-device), Vision, EventKit and [Vortex](https://github.com/twostraws/Vortex) for the confetti.

## First-time setup in Xcode

1. Open `ForLater.xcodeproj`.
2. For both the **ForLater** and **ForLaterShare** targets, open **Signing & Capabilities** and choose your team.
3. If Xcode flags the App Group or iCloud container, click the refresh button next to each, or remove and re-add them:
   - App Groups: `group.com.jessesheehan.ForLater`
   - iCloud (CloudKit): `iCloud.com.jessesheehan.ForLater`
4. Run the **ForLater** scheme on your iPhone, then share a screenshot to "For Later" from the share sheet.

If the bundle IDs are already taken, change `com.jessesheehan.ForLater` in both targets and in `Shared/DataStore.swift`.

Requires iOS 26 or later. On-device AI needs an iPhone with Apple Intelligence, and reading images directly needs iOS 27.

## Coming next

- Snooze from a notification, and Home Screen widgets
- The Mac app
