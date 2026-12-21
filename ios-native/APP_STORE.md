# App Store text for DayBoard: Student Planner

Copy these into App Store Connect and the website. Nothing here is a secret.

## Web addresses

- Privacy Policy URL: https://getdayboard.app/privacy
- Support URL: https://getdayboard.app/support
- Marketing URL: https://getdayboard.app
- Terms: https://getdayboard.app/terms

Before outside testers or App Review, the "Draft for review" notice on the privacy and terms pages must be gone.

## 1. Privacy policy additions (dayboard.dev/privacy)

Change "It applies to the DayBoard website and the DayBoard Android app" to:

> It applies to the DayBoard website, the DayBoard Android app and the DayBoard iPhone app.

Add to "Your account":

> If you sign in with Apple, we receive your name, if you choose to share it, and either your email address or a private relay address that Apple creates for you. DayBoard never sees your Apple Account password.

Add to "Services that help run DayBoard":

> **Cloudflare** checks that a person, not a bot, is signing in, signing up or resetting a password with an email address. It receives technical information about your device and connection to do this.

Add a section "On your iPhone":

> - **Smart Scan** reads schedules from your camera or photos entirely on your iPhone. Your photos and the text in them are never sent to us or anyone else. Only the items you choose to add are saved.
> - **Widgets, Live Activities and reminders** use a copy of your upcoming plans kept on your iPhone.
> - **The assistant** asks for your permission before it sends anything to Anthropic. You can turn that off in the assistant at any time.

Add to the deletion section, and to dayboard.dev/delete-account:

> In the iPhone app, go to More → Settings → Profile → Delete account. This permanently deletes your account and everything in it. If you use Sign in with Apple, DayBoard's access to your Apple Account is removed too.

## 2. App Privacy answers (App Store Connect → App Privacy)

Tracking: **No**. Every type below is **linked to the user** and used only for **App Functionality**.

| Apple's category | Why |
|---|---|
| Contact Info → Name | Display name |
| Contact Info → Email Address | Account |
| Identifiers → User ID | Account |
| User Content → Photos or Videos | Profile picture, if chosen |
| User Content → Other User Content | Tasks, classes, grades, habits, notes, focus sessions, assistant questions |
| Other Data | Birthday (month and day), pronouns, timezone |

Smart Scan photos are not collected, because they never leave the iPhone.

## 3. App Review notes

> DayBoard is a planner for students. It can be used without an account: choose "Continue without an account".
>
> Demo account: (add the email and password here in App Store Connect only)
>
> Account deletion: More → Settings → Profile → Delete account, then type DELETE. For Sign in with Apple users this also revokes the Apple token.
>
> Smart Scan reads a photographed schedule on the device using Apple's Vision framework. Nothing is uploaded, and nothing is added until the user confirms it.
>
> Canvas import is optional and uses the calendar feed link that Canvas gives each student.

## 4. TestFlight "What to Test"

> Please try signing in with Apple, adding classes and tasks, Smart Scan, habits, Insights, widgets and Live Activities. Tell us about anything confusing or broken.
