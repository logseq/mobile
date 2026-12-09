# ADR 005 · Mobile task reminders and Apple Reminders sync

- Status · Proposed
- Date · 2026-12-09

## Context

Logseq Mobile uses Scheduled and Deadline to plan tasks. Its repeat rules can advance task dates
when an occurrence is marked Done. Users want to opt in to reminders for dated tasks and set
individual reminders when needed, including annual reminders such as birthdays. A task can appear
in both Logseq and Apple Reminders and should still have a single app responsible for alerting the
user.

[Task dates](003-journal-task-dates.md) ·
[Mobile repeat rules](../../shared/src/logseq/core/task_recurrence.ml)

## Decision

### Choose how Logseq reminds you

- Keep **Remind me** in each task's menu in Tasks. Offer **In 20 minutes**, **In 1 hour**,
  **In 3 hours**, **Tomorrow**, **Next week**, and **Custom…**. Save the selected date and time
  to Scheduled and enable a manual alert for that occurrence. Clearing the manual alert keeps
  the Scheduled date. Custom accepts a date and time.
- Scheduled and Deadline changes are silent by default. A default-off setting on iOS and Android lets users
  enable automatic Logseq alerts for eligible dated, nonrecurring tasks. Use Scheduled when set
  and Deadline otherwise. Date-only values use 09:00 local time, and timed values retain their instant.
  Calendar selections in datetime properties carry their day in the graph's existing key-value store.
  The Tasks menu can set an individual reminder regardless of that setting.
  A manual reminder takes precedence over the automatic reminder for the same occurrence. Send one
  Logseq alert per occurrence and skip automatic catch-up alerts for past dates.
- A task linked to Apple Reminders shows **Reminded by Apple** in the task menu. Apple owns its
  alerts even when the Apple item has no alert configured. Suppress automatic and manual Logseq
  alerts and cancel any pending Logseq alert for that task when the device adopts the link. A device
  that is offline can apply the cancellation only after it receives the link.

### Sync with Apple Reminders

- Apple Reminders is the only external integration in the first release. Enable it on iOS
  with explicit consent and scope it to one user-selected writable list for a Logseq graph.
  EventKit requires full Reminders access. Show the list and graph before enabling sync, since
  task fields written to the list can sync through the user's Apple account.
- Designate one device per graph to sync with Apple Reminders in both directions. The designated
  device is an iPhone in the first release. A future macOS client can take over the same role.
  Other Logseq clients edit and receive tasks through graph sync. Apple reconciliation resumes
  when the designated device can run it again. To switch devices, stop Apple sync on the previous
  device before enabling it on the new one. The new device verifies the configured list and
  existing links before writing to Apple.
- Sync plain-text titles, Scheduled, Deadline, priority, and completion of linked tasks in both
  directions. Map Deadline to the Apple due date, preserving date-only values. Map Scheduled to
  the Apple time-based alert, using 09:00 local time for a date without a time. Existing Logseq
  values take precedence when establishing a baseline for Scheduled and priority. Apple High maps
  to Logseq High, and Logseq Urgent maps to Apple High. Keep custom priority values in Logseq.
  Leave Scheduled alone when an Apple task has multiple timed alerts because the corresponding
  alert cannot be identified uniquely.
- A title containing a page reference, block reference, inline tag (`#tag` or `#[[tag name]]`),
  or other Logseq markup is protected from Apple title writes regardless of edit time. Check the
  current Logseq title when applying the write. Export a plain-text preview and keep reference IDs
  and referenced block content in the graph. Apple title edits stay in Apple while this preview is
  in use. Export a fresh preview when the Logseq title changes. If the title becomes plain text
  again, publish the current Logseq title and establish a new baseline before accepting Apple title
  edits. Import eligible Apple titles as literal text.
- Keep tags, custom properties and their values, child blocks, and rich content in Logseq. Map
  Apple completion to the task's Done action and preserve Logseq's active status values during
  unrelated syncs. Preserve Apple-specific fields outside the mapping, such as notes
  and location alerts.
- When a Logseq task is canceled, stop its linked Apple reminder and keep the Logseq status
  Canceled. Suspend the Apple repeat rule before closing the reminder so no new occurrence is
  created. Restore the rule when the task is reopened in Logseq.
- Reconcile against the last synced values. Merge independent field edits. When both the Logseq
  task and its Apple reminder have changed the same bidirectional field since the last sync,
  the most recent edit wins. Exact timestamp ties favor Logseq. Compare source edit times, and leave
  the field unresolved if either time is missing. Apply title protection before comparing edit
  times. Treat a completion as an operation on a specific occurrence.
- If a list or item cannot be read because access is unavailable, retain the last known link
  and show the sync as paused. Resume reconciliation when iOS can read the selected list again.
  Apple alerts can remain active during the pause, so Logseq stays silent for linked tasks.

### Apply deletions in the intended direction

- Deleting a linked task in Logseq deletes its corresponding Apple item. Apply this only to a
  confirmed task deletion with a verified one-to-one link. Keep a pending deletion across retries
  so a stale Apple copy cannot be imported back into Logseq. If the task is restored before
  the Apple deletion is applied, cancel that pending deletion.
- When an Apple item is confirmed deleted, keep the Logseq block, properties, children, and
  references. Show **Apple reminder removed**. Keep the task silent until the user sets another
  reminder or explicitly creates a new link.
- Unlinking an item or disabling sync preserves both copies. Missing permissions, an inaccessible
  list, an item moved to another list, and an unresolved identifier require reconciliation
  before treating an item as deleted.

### Advance each recurring occurrence once

- Keep the repeat rule in the system where the series was configured, and sync occurrence dates
  and completion actions. Each system retains its own rule format. For a linked task, Apple always
  delivers the alert.
- For a Logseq recurrence, a Done action from either app completes the current occurrence in
  Logseq. Logseq calculates the next date with its existing repeat rule and updates the linked
  Apple item for that occurrence, including the next alert time when a series alert is configured.
  Moving Deadline alone leaves the separate absolute alert in place. Logseq advances that alert
  when its repeat rule advances Scheduled.
  The Apple item represents one occurrence at a time and has no independent repeat rule.
- For an Apple recurrence, a Done action from either app completes the current Apple occurrence.
  Sync the next occurrence that Apple produces back to Logseq. Apply a completion once even if
  the same change arrives through both graph sync and EventKit or is retried.
- If both sides have a repeat rule for a linked task, preserve both rules and pause sync of
  occurrence dates and completions for the series. Show the conflict so the user can choose which
  app owns recurrence and clear the other rule before sync resumes. Apple can continue running its
  existing series while sync is paused.
- For example, completing the December 7 occurrence of a weekly task should show December 14
  in both apps. Use an Apple annual series for birthdays that should remain scheduled independently
  of subsequent Logseq launches. Preserve the repeat rule on its original side, including
  Logseq's intervals measured from completion.

## Implementation and verification

Use the shared graph mutation path for task fields on mobile. Keep the EventKit bridge in the iOS
host and persist the graph, list, block, and Apple item association. Reconcile the configured graph
and list on the designated device. Refresh on foreground activation and EventKit store changes. Use the
local and external Apple identifiers together with list context to resolve a link. EventKit can
replace a local identifier after a full sync, and external lookups can return multiple candidates.
Pause the affected link if it cannot be resolved uniquely. Retry writes with the same association
and occurrence so replays do not create duplicate items, advance dates twice, or delete another item.

For Logseq local alerts, use `UNUserNotificationCenter` on iOS and `AlarmManager` on Android.
Use a stable graph and task identity to replace or cancel pending alerts. Restore Android schedules
after a reboot. Show when notification permission is blocked and when Android can only schedule
an inexact alert. Android Force stop can prevent delivery until the user reopens the app. Apple
and Logseq alerts remain subject to the device's notification settings.

Before implementing sync, confirm EventKit behavior on a real iPhone with an iCloud Reminders
list. Verify how completing a recurring item exposes its successor, how date-only deadlines and
alerts round-trip, and which identifiers survive list moves and account resync. Verify both
completion directions for weekly and annual series, two devices completing the same occurrence,
and a Logseq interval measured from completion. Verify that either side can win a same-field
conflict, that timestamp ties favor Logseq, and that a newer Apple title edit preserves a title
with a page reference, block reference, or inline tag. Include cases where a title gains or loses
a reference or tag between syncs. Confirm that date and completion edits preserve task properties
and that a second repeat rule pauses occurrence sync. Exercise both deletion directions, unlinking,
deletion retry, and a task restored before its Apple deletion is applied. On both platforms, verify that dated
tasks stay silent with automatic reminders off, and that a manual reminder replaces an automatic
reminder for the same occurrence. Check that adopting an Apple link cancels a pending Logseq alert
and keeps the task silent in Logseq even if Reminders access is revoked. On both mobile platforms,
verify that a manual Logseq alert survives normal app backgrounding and process termination and
that edits and cancellation replace or remove the pending request.

With two iPhones on the same graph, verify that only the designated device reconciles with Apple
and that edits from the second phone reach Apple through graph sync. Verify that a handoff preserves
existing links and that pending changes do not cause duplicate Apple items or completions.

[EventKit access](https://developer.apple.com/documentation/eventkit/accessing-the-event-store) ·
[EventKit store changes](https://developer.apple.com/documentation/eventkit/updating-with-notifications) ·
[Local item identifier](https://developer.apple.com/documentation/eventkit/ekcalendaritem/calendaritemidentifier) ·
[External item identifier](https://developer.apple.com/documentation/eventkit/ekcalendaritem/calendaritemexternalidentifier) ·
[iOS local notifications](https://developer.apple.com/documentation/usernotifications/scheduling-a-notification-locally-from-your-app) ·
[Android alarm scheduling](https://developer.android.com/develop/background-work/services/alarms/schedule)
