# Unwindow: ideas, 22 December 2026

From the code and the past decisions only; no complaints were gathered for this app. Best first. "Draft" names the
branch. What bounds them: no new settings, the shortcut means the same every time, macOS's own look and words.

1. **The shortcut on a bare desktop brings the windows back** (draft/bring-back). Today such a press does nothing.
   - Helps: everyone, daily: a look at the desktop, a file taken from it, a call with the screen shared, and then back
     to work without a click in the Dock for every app.
   - Cost: about 150 lines with the memory of the last press; no control.
   - Could go wrong: a press meant to hide that shows. So anything on screen always hides, and quick presses count as
     one. Until now "nothing comes back by the shortcut" was a rule of the app; its reason, that apps return the usual
     way, holds for one app and not for ten.
2. **The green button keeps this one** (draft/green-keeps). The click that clears everything, on the green button,
   leaves that window's app.
   - Helps: whoever wants one thing in front, a few times a day.
   - Cost: about 60 lines; no new row, the modifiers are shared.
   - Could go wrong: macOS's own menu over the green button; other windows of the same app stay.
3. **Full screen comes back as full screen.** With idea 1: the windows taken out of it go back in.
   - Helps: people who work in full screen; without it a return costs them the layout.
   - Cost: about 40 lines on top of idea 1; each window animates for about 0.7 s.
   - Could go wrong: several Spaces sliding by at once.
4. **A press while a file is dragged**: the windows go, the file stays under the pointer, drop it on the desktop.
   - Helps: everyone who drags to the desktop, weekly.
   - Cost: perhaps nothing, the shortcut may already do it. Needs a try on a Mac; a drag may end when its app hides.
5. **Bring the windows back from the command line**: `unwindow-cli back`, for scripts and Shortcuts.
   - Helps: few, but for them it makes "clear, take a picture, return" one line.
   - Cost: the running app has to answer the command; about 50 lines on top of idea 1.
6. **Say what stayed.** When something is left after a press (a full-screen window without Accessibility, a window that
   refuses), the window of Unwindow names the app on its status line.
   - Helps: whoever wonders why one window is still there; rarely.
   - Cost: about 20 lines, no new element.
7. **Clear when the screen begins to be shared.**
   - Helps: people in calls, daily for some.
   - Could go wrong: there is no public way to know that sharing begins, and it would need a switch. Not now.
8. **Hidden after a time without a touch**, as a screen saver.
   - A setting, and windows gone without being asked. Against what the app is.

Considered and left out:
- **Hold the shortcut to look, let go to return.** macOS has it in Show Desktop, and it would give one key two meanings.
- **Pause the music on a press.** Only by private calls, and hiding windows says nothing about sound.
- **Exceptions for chosen apps.** A list to keep, and the promise "every window" would no longer hold.
