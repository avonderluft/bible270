# Bible 270

[![Rails CI](https://github.com/avonderluft/bible270/actions/workflows/railsci.yml/badge.svg)](https://github.com/avonderluft/bible270/actions/workflows/railsci.yml) [![Test Coverage](https://img.shields.io/coverallsCoverage/github/avonderluft/bible270?branch=main&cacheSeconds=300)](https://coveralls.io/github/avonderluft/bible270?branch=main) [![Gem Version](https://img.shields.io/gem/v/bible270)](https://rubygems.org/gems/bible270) [![Downloads](https://img.shields.io/gem/dt/bible270)](https://rubygems.org/gems/bible270) [![GitHub Release Date - Published_At](https://img.shields.io/github/release-date/avonderluft/bible270?label=last%20release&color=seagreen)](https://github.com/avonderluft/bible270/releases)

A **Rails engine** for whole-Bible reading plans. Readers check off readings, share reflections, and follow one another’s progress.

Created for [Kingdom Movement School of Ministry](https://www.kmsm.life/) and designed to work with [ComfyMiddleSeat](https://github.com/avonderluft/comfy-middle-seat) CMS, it also works in other Rails apps.

See the [architecture walkthrough](docs/architecture.md) for implementation details and the [changelog](CHANGELOG.md) for release history.

## The plan

**Bible 270** covers the whole Bible in 270 days, with three daily tracks balanced by verse count:

- **Old Testament** — once through Genesis–Malachi, excluding Psalms and Proverbs.
- **New Testament** — once through, with longer chapters divided to fill 270 days.
- **Psalms & Proverbs** — once each, interleaved over days 1–269, then **Psalm 1 again on day 270**. Proverbs 31 finishes on day 269; Proverbs occupies 91 days.

By default, psalms of 25 verses or fewer stay whole. Longer chapters use selected breaks or balanced divisions; **Psalm 73 stays whole**, **Psalm 69 splits into verses 1–19 and 20–36**, and **Psalm 119 has eleven 16-verse readings** (two acrostic stanzas each). Parts of a divided chapter always fall on consecutive days. See [Tuning the plan](#tuning-the-plan) for overrides.

The Old Testament and Revelation 22 finish on day 270 alongside Psalm 1. Daily readings average 115 verses (range 76–166).

**Plus95** adds days 271–365 without changing the first 270 days. Its three daily portions are **Gospels & Acts**, **Epistles & Revelation**, and **Psalms & Proverbs**, resuming at Psalm 2. Readings average 119 verses per day (range 109–131). Turning +95 off hides its readings and check-offs without deleting them. Reflections stay visible.

**[M’Cheyne](https://www.bibleplan.org/plans/mcheyne)** is a separate 365-day plan with two morning and two evening readings each day. It covers the Old Testament once and the New Testament and Psalms twice.

**[Chronological Bible in a Year](https://www.bibleplan.org/plans/chronological)** follows the whole Bible in historical order over 365 days, with one check-off per listed passage.

**[7 day Thematic](https://www.bibleplan.org/plans/365-day-plan)** covers the whole Bible in 365 days, rotating through seven themes. The cycle starts on Day 1 regardless of weekday.

Use **Profile → Plan length** to choose a plan or follow the run default. Admins can make the same choice on a reader’s Admin page. Turning +95 on or off within Bible 270 keeps the current attempt. Switching to a different schedule requires confirmation and starts at Day 1 today.

Use **Profile → Restart your plan** to start again, even on the same plan. Your group stays on its schedule, and old check-offs are kept as history. Your public profile and Community show current progress separately from past completions. The public **Reflections** page shares posts across plans with their original passages where known.

Use **My Progress → Print checklist** for a compact black-and-white copy of your plan, with a box for each passage.

Community lists readers alphabetically. Signed-in readers, including admins in non-admin view, see progress bars and completed-day counts. A line marks today on active schedules, except undated, future, or ended ones. Visitors see names and join dates; management links and ahead/behind labels are admin-only.

## Requirements

- **Ruby >= 3.2** and a **Rails >= 7.2** host app. CI covers selected combinations through Ruby 4.1 / Rails 8.1; check your host's dependencies before upgrading Ruby.
- Turbo JavaScript for check-offs without a page reload. The gem includes `turbo-rails`; ordinary HTML forms remain available without JavaScript.
- For picture uploads and backfills: **Active Storage** and **libvips** with PNG, JPEG, GIF, and WebP support on each upload/backfill host. Install with `sudo apt-get install libvips-tools` (Ubuntu) or `sudo pacman -S libvips` (Arch). The gem includes `image_processing` and `ruby-vips`; libvips loads only for optimization, not avatar display.

JavaScript controls show pending, success, and retry feedback. Repeating a request keeps the intended check-off or like state.

## Install

Run installation commands from the **host Rails application**.

```ruby
# Gemfile
gem "bible270"
```

<details>
<summary>Other sources</summary>

Use one of these instead:

```ruby
gem "bible270", git: "https://github.com/avonderluft/bible270.git", branch: "main"
gem "bible270", path: "<path_to_your_local_copy>/bible270"
```
</details>

```bash
bundle install
bin/rails generate bible270:install
```

The interactive generator:

1. Chooses the mount path and email/OmniAuth sign-in methods.
2. Adds known OmniAuth strategy gems and offers to bundle them.
3. Offers to install Active Storage for avatars, copies migrations, and offers to run them.
4. Writes `config/initializers/bible270.rb` and, for social sign-in, `omniauth.rb`.
5. Adds `mount Bible270::Engine, at: Bible270.config.mount_at` to your routes.

Defaults use `/daily-bread` with email and GitHub sign-in. **Configure mail delivery, provider credentials, and OAuth callback URLs** as listed by the generator. Migrations run before initializers are written; the copied migrations belong to your app, with no duplicate engine migration path.

For non-interactive setup:

```bash
bin/rails generate bible270:install --defaults \
  --mount-at=/daily-bread --providers=github,google_oauth2 \
  --mailer-from=no-reply@example.org --no-migrate
```

| Flag | Effect |
|------|--------|
| `--defaults` | Skip prompts; use supplied options and defaults |
| `--mount-at=PATH` | Mount path (default `/daily-bread`) |
| `--providers=a,b` | OmniAuth providers; `--providers=` for none |
| `--email` / `--no-email` | Enable or disable email sign-in |
| `--mailer-from=ADDR` | From address for sign-in emails |
| `--bundle` / `--no-bundle` | Run or skip bundling added strategy gems |
| `--migrate` / `--no-migrate` | Run or skip migrations |
| `--active-storage` / `--no-active-storage` | Install or skip missing Active Storage tables |

Re-running skips existing strategy gems and reuses the mount, moving it above catch-all routes if needed. Rails prompts before overwriting initializers. Complete any skipped bundling or migrations before using affected features.

<details>
<summary>Manual installation</summary>

```ruby
# config/initializers/bible270.rb
Bible270.configure do |config|
  config.mount_at = "/daily-bread"
  config.email_sign_in = true
  config.mailer_from = "no-reply@example.com"
  config.omniauth_providers = [] # email only; see Authentication for OmniAuth
end
```

```ruby
# config/routes.rb — before catch-all routes
mount Bible270::Engine, at: Bible270.config.mount_at
```

```bash
bin/rails bible270:install:migrations
bin/rails db:migrate
```

For picture uploads, also enable and install Active Storage if missing:

```bash
bin/rails active_storage:install
bin/rails db:migrate
```

Configure Action Mailer delivery and, if needed, [OmniAuth](#social-sign-in).
</details>

### Upgrading

**Back up the host database before migrating.** From the host Rails app (no generator re-run needed):

```bash
bundle update bible270
bin/rails bible270:install:migrations # skips existing copies
bin/rails db:migrate
```

Review the [changelog](CHANGELOG.md) before deploying and run **all current migrations**, not just those for features you use.

- `20260101000024` saves existing readers and progress as the first run. **This migration cannot be rolled back without losing run history.** Keep a pre-migration backup for recovery.
- `20260101000025` enables admin roles in the panel. Configured admins become Site-admins and keep their access.
- `20260101000026` saves restart snapshots so future new runs can be reverted.
- `20260101000027` stores admin-added Scripture frame texts.
- `20260101000030` and `20260101000031` add Plus95 defaults and reader overrides.
- `20260101000032` adds personal restarts; `20260101000033` and `20260101000034` store the chosen schedule and reflection origins.
- `20260101000035` allows any supported plan to be the group default for a new run.

**Schedule changes do not remap existing day-based check-offs.** Compared with 1.13.3, the current default Psalms/Proverbs assignments differ on days 112–113 and 117–270, including the closing Psalm 1 reading. Review the effect on an active group before upgrading.

### Reconciling a copied database

A copied database may already contain the tables but have migration versions that differ from your app's timestamped copies. Preview reconciliation first:

```bash
bin/rails bible270:migrations:reconcile
```

The task matches Bible270 and generated Active Storage migrations by name, then checks tables, columns, indexes, and foreign keys—not just table existence. **Review the preview and back up the database** before applying:

```bash
APPLY=1 bin/rails bible270:migrations:reconcile
bin/rails db:migrate
```

Preview writes nothing. Apply records verified versions in `schema_migrations`, without changing application tables. Missing changes remain pending for `db:migrate`.

## Mount point

Set the path in one place:

```ruby
# config/initializers/bible270.rb
Bible270.configure do |config|
  config.mount_at = "/daily-bread"
end
```

Routes use `mount_at`; OmniAuth uses `Bible270.config.auth_path_prefix` (`"<mount_at>/auth"`). Engine sign-in links use `request.script_name` at runtime. `"read270"`, `"/read270"`, and `"/read270/"` normalize to `/read270`; nested paths and `/` also work.

When moving the mount, update **provider-dashboard OAuth callback URLs** and **CMS links** manually. Set `config.omniauth_path_prefix` only if OmniAuth needs a separate path.

> **Load order matters:** `bible270.rb` must load before `omniauth.rb`. Rails' alphabetical initializer order handles these names. If you rename them, preserve that order or set `mount_at` in `config/application.rb`.

## Authentication

Use passwordless **email links**, **OmniAuth social sign-in**, or both. Set `omniauth_providers = []` for email-only or `email_sign_in = false` for social-only. Reading is public; participation requires a reader account by default.

### Email links

Configure working Action Mailer delivery and a permitted sender address:

```ruby
Bible270.configure do |config|
  config.email_sign_in = true
  config.mailer_from = "no-reply@example.com"
  config.email_sign_in_ask_name = true
  config.email_sign_in_require_name = true   # first and last name
  # config.email_sign_in_ttl = 20 * 60       # link lifetime in seconds
  # config.email_sign_in_max_per_window = 5  # requests per address
  # config.email_sign_in_window = 15 * 60
  # config.email_sign_in_deliver_later = true # requires an Active Job worker
end
```

- Links are single-use and expire after 20 minutes by default. Tokens are 256-bit and URL-safe.
- Only a **SHA-256 token digest** is stored, not the raw token or a password. Records still contain personal data, including email addresses.
- All valid-address requests get “Check your inbox,” whether known, unknown, or rate-limited, to avoid revealing accounts.
- Names come from the reader or email address (`mary.anne.smith@…` → “Mary Anne Smith”). Email readers use `provider: "email"`.
- Schedule `Bible270::SignInToken.sweep!` to remove expired or consumed records older than seven days by default.

### Social sign-in

The installer adds known strategy gems, writes the initializer, and prints callback URLs to register, such as `https://example.com/daily-bread/auth/github/callback`. The gem already includes `omniauth` and `omniauth-rails_csrf_protection`.

To add a provider manually, install its strategy gem, list it in `config.omniauth_providers`, and register it with OmniAuth:

```ruby
# config/initializers/omniauth.rb
Rails.application.config.middleware.use OmniAuth::Builder do
  # Applies to providers declared below; Builder has no path_prefix method.
  options path_prefix: Bible270.config.auth_path_prefix
  provider :github, ENV["GITHUB_CLIENT_ID"], ENV["GITHUB_CLIENT_SECRET"]
end

OmniAuth.config.on_failure = proc { |env| Bible270::SessionsController.action(:failure).call(env) }
```

```ruby
# config/initializers/bible270.rb
Bible270.configure do |config|
  config.mount_at = "/daily-bread"
  config.omniauth_providers = [:github] # or [:github, [:google_oauth2, "Google"]]
  config.parent_controller = "::ApplicationController"
end
```

**Sign-in must POST with a CSRF token** to `<mount>/auth/:provider`. The engine uses `button_to`; do the same for custom controls. OmniAuth 2 rejects GET sign-in to address [CVE-2015-9284](https://nvd.nist.gov/vuln/detail/CVE-2015-9284).

The engine accepts only local return paths and resets the session on sign-in and sign-out to prevent session fixation. It stores provider, uid, name, email, and avatar URL, not OAuth access tokens or passwords.

### Use your own users

Set a resolver to use host authentication instead of the engine's reader-session lookup:

```ruby
config.current_reader_resolver = lambda do |controller|
  user = controller.send(:current_user)
  next nil unless user
  Bible270::Reader.for_owner(user, display_name: user.try(:name) || user.email,
                             email: user.try(:email), avatar_url: user.try(:avatar_url))
end
```

`Reader.for_owner` links any host model polymorphically. CMS administrator authentication is separate from public-reader authentication; email or OmniAuth is usually simpler for public visitors.

## Admin panel

The panel at `<mount>/admin` returns **404** for unauthorized readers. Configure Site-admins in the host initializer:

```ruby
config.admin_emails = %w[andrew@example.org]
# or
config.admin_resolver = ->(reader) { reader.email.to_s.end_with?('@example.org') }
```

The `admin_resolver` callback takes precedence over `admin_emails`.

- **Site-admins** can grant or revoke admin access on any reader's Admin page, including alumni, and delete other admins. Configured Site-admins cannot be demoted or deleted in the UI.
- **Admins** manage readers but cannot change roles or delete privileged readers.
- Roles persist across runs, independently of **Active/Alumni** status. Site-admins can change their own membership status.

Authorized readers get an **Admin** link. **View as non-admin** hides admin details and disables all administration for this session, including role and membership changes. You remain signed in; reflections and active check-offs still work. Use **Return to admin view** in the Admin tab or sign in again to restore access. Roles and other sessions are unchanged.

Reader pages start with **Progress sync**, **Their reflections**, and **Completions** collapsed. Completion counts, percentage, and schedule status remain visible.

The panel supports:

- Sort active readers by name, completed days, activity, or consistency; **Reader Stats** follows the same sort.
- Edit profiles, themes, notification preferences, and the completion-dove setting.
- Adjust active readers' start dates; check-offs stay tied to day numbers.
- Set progress through day N, **clearing completions after N**, or toggle individual days.
- Mark readers as alumni, reactivate them, and view past-run history.
- Delete unprotected readers **and all their check-offs and reflections across runs**.
- Hide (reversibly) or delete reflections at `<mount>/admin/comments`. Posts are public immediately, without approval.
- Manage [Scripture frame](#scripture-frame) texts.
- Link readers to trusted instances for [one-way progress sync](#progress-sync).
- Send individually addressed email: **Write to everyone** reaches active readers; **Write to all admins** includes alumni admins. Both require an email address.

To print a progress report ordered by completed days:

```bash
docker compose exec -e RAILS_ENV=production rails bin/rails bible270:readers:list
```

The report defaults to active readers, showing completed days, last activity, and status: on track, ahead, behind, or undated.

### Runs and alumni

Under **Admin → Start a new run**, enter a start date, choose a plan, then confirm. The chosen plan is the default for the new run. This:

- Archives the current memberships and freezes their calendars and statistics.
- Makes all current Admins and Site-admins active in the new run, with zero progress and no personal start date. Previous progress stays in read-only history.
- Leaves other readers as alumni and opens enrollment, even if the installation started with `config.enrollment_open = false`.
- Keeps reader accounts, photos, check-offs, reflections, replies, likes, and admin roles.

**Revert to previous run** restores saved memberships (including admins), personal dates, the shared-date override, and enrollment settings. Newcomers become alumni; both runs' progress and discussions remain, and roles do not change. Confirm to proceed. Revert requires a restart made after migration `20260101000026`. Without a saved date override, the current site configuration applies.

Alumni can sign in, view Community's **active-reader list**, and post, reply to, and like reflections. Earlier reflections remain visible under the same moderation rules. Archived check-offs are read-only and excluded from current statistics and daily completer lists.

**Show / Hide Active Readers** starts expanded and remembers your choice for the current tab's sign-in session. Sorting and Reader Stats remain accessible when collapsed.

**Show / Hide Alumni** starts collapsed. Alumni use the selected sort and frozen statistics. Expand **Completed** for dates of finished 270- or 365-day runs. Each row has a confirmed **Make Active** button. Reader Stats includes active readers only.

Only admins reactivate alumni; signing in or posting does not re-enroll them:

- **New run:** zero completions and no personal start date; old history stays intact.
- **Same run:** progress and personal start date are preserved.

Each reader’s **Reading history** shows past plans, their dates, and completed days.

Admin templates include `bible270/shared/admin_confirmations`, even with custom layouts. Keep this partial in host template overrides; no layout include is needed.

### Progress sync

Admins can link existing, active accounts with the same email. Readers only need to sign in on the primary site. New check-offs sync one way from the primary site; **Sync existing progress** copies earlier check-offs. Neither action removes check-offs, changes dates, or copies reflections.

Bible 270 and Plus95 can sync with each other. Extra check-offs stay hidden until +95 is enabled. All other plans require the same schedule on both sites.

Install migration `20260101000028` on every participating installation. Site administrators configure trust in their host initializers; no destination credentials are entered in Admin.

On the **primary**:

```ruby
config.progress_sync_instance_id = 'primary'
if (sync_secret = ENV['B270_PRIMARY_CHURCH_SYNC_SECRET'])
  config.progress_sync_destinations = {
    'church' => {
      label: 'Church', url: 'https://church.example/daily-bread',
      secret: sync_secret
    }
  }
end
```

On the **destination**:

```ruby
if (sync_secret = ENV['B270_PRIMARY_CHURCH_SYNC_SECRET'])
  config.progress_sync_sources = { 'primary' => { secret: sync_secret } }
end
```

Supply the secret at container runtime, not during image builds. Without it, sync stays disabled.

Use the same randomly generated secret on both sides, at least 32 characters; `bin/rails secret` can generate one. Use a separate secret for each destination. URLs must be canonical HTTPS engine mount URLs, without redirects. Trust authorizes the primary's admins to link accounts by email; grant it only to installations you control or trust.

Schedule this command **every minute on the primary**, using the host's scheduler:

```bash
RAILS_ENV=production bin/rails bible270:progress_sync:deliver
```

If the host already has a **persistent Active Job backend and running worker**, also set `config.progress_sync_deliver_later = true` for immediate delivery. Keep the scheduled task for retries and recovery; inline and in-memory adapters are not used. No worker is needed on destinations.

In **Admin → reader → Progress sync**, select a destination, **Find account**, then **Link account**. Repeat for other destinations. Use **Sync existing progress** when wanted. Status, pending deliveries, and the latest result appear beside each link; **Unlink** stops queued updates without deleting progress. A request already being delivered may still finish.

Links are tied to each reader’s current attempt; start dates may differ. Relink after a personal restart, run restart or revert, reactivation, or a change to the reading assignments. Imported check-offs are not forwarded. If delivery keeps failing, check the error, relink, and sync existing progress again if needed.

### Consistency ranking

Consistency is the average end-of-day score on a dated schedule:

`100 + 5 × min(days ahead, 7) − 10 × days behind`

A score of 100 means on track on average, not 100%. Negative scores display as `0` but keep their true ranking. All Admin sorts show scores, on-track/ahead percentages, and evaluated-day counts; consistency sort adds an explanation and **Rank** column.

- Evaluation runs from the later of plan start or joining the run (`joined_at`) through the earlier of yesterday or plan end, in the plan's time zone. Archives use frozen dates and stop before the archive date. Joining late does not reset the scheduled day.
- A day counts when all required readings are checked off, using the latest check-off timestamp. Early completions carry forward; today's catch-up does not improve previous evenings.
- Readers with seven or more evaluated evenings rank first, then **Provisional** readers with one to six, then **Not ranked** readers with none.
- Rank uses unrounded score, then on-track/ahead percentage, then evaluated days. Ties share ranks (`1, 1, 1, 4`), ordered by name and ID. Unranked readers show a dash.

This is **reconstructed history, not an audit log**. Rechecking readings, bulk progress edits, or date changes can alter active-run scores. Completion timestamps record entry time, not necessarily reading time. No snapshot job is required.

## Reflections and notifications

Reflections are ordered by latest approved reply, with day and author filters and new-activity indicators. Hover over or focus a heart to see who liked the reflection and the date of each like, in the site’s time zone.

Drafts stay in this browser for up to **30 days**, clearing after a successful post. Blocked or full storage triggers a warning but does not prevent posting. **Clear browser storage on shared devices** to remove drafts.

Type `@` for up to five reader-handle suggestions; manual mentions work without JavaScript. **Formatting** adds bold, italic, quotations, lists, links, and YouTube videos. **Preview** applies the same safety filtering as posts. Existing reflections stay plain text unless converted; without migration `20260101000021` (`body_format`), the composer also uses plain text.

With `config.mention_notifications` enabled, readers or admins can choose email for all reflections/replies, only direct replies and mentions, or none. Broad notices use BCC and exclude alumni. Personal notices are individually addressed and still reach opted-in alumni; saved preferences are kept.

Migration `20260101000018` adds broad notifications without changing existing choices; `20260101000022` makes them the default for new readers only. Follow [Upgrading](#upgrading) to install these and the visit-tracking migration (`20260101000017`).

To **override every existing reader's preference** with “Every new reflection and reply”:

```bash
bin/rails bible270:notifications:enable_all
```

With Docker Compose:

```bash
docker compose exec -e RAILS_ENV=production rails bin/rails bible270:notifications:enable_all
```

### YouTube videos

The **Video** button accepts YouTube watch, share (`youtu.be`), Shorts, live, and embed URLs, plus an optional name. It inserts a marked Markdown link in its own paragraph:

```markdown
[YouTube video](https://www.youtube.com/watch?v=aB3_dE-fG12 "bible270-video")
```

Preview and posts show **View video** or **View video ‘Name’**. No remote thumbnail or player loads until playback is requested. The player uses `www.youtube-nocookie.com` without autoplay. **Loading it shares the reader's IP address and request metadata with YouTube**; privacy-enhanced mode is not anonymous.

**Open on YouTube** works without JavaScript or when embeds are blocked, opening a new tab with `rel="nofollow ugc noopener"`. Emails use ordinary links with the optional name. Unmarked or unsupported links stay links; start times and playlists are not retained. No API key, extra gem, or migration is needed; uploads are not supported.

For a host Content Security Policy (CSP), add `https://www.youtube-nocookie.com` to existing **`frame-src`**; do not replace the policy or allow arbitrary frames. Custom layouts must render `bible270/shared/video_embeds` once.

## Scripture frame

Hover over the bread icon for **3 seconds**, or open it immediately by tap, click, or Enter/Space. The random, theme-matched frame closes when you leave a hover preview, press Escape, click outside, or select the bread again.

Completion frames stay fully visible for **5.5–30 seconds**, based on passage length. The optional dove flies toward the reader and fills the screen with light before fading with the frame. After the dove finishes, the next day opens automatically if there is one. If the dove is disabled, reduced motion is on, or you dismiss the animation with Escape, you stay on the current day.

The popup and completion frames share a shuffled rotation: each enabled text is selected before repeating, without back-to-back repeats when alternatives exist. Changing the available texts starts a fresh round. Migration `20260101000029` saves signed-in readers' rotation across visits and devices; visitors and installations awaiting migration use browser-session rotation.

The [bundled YAML catalog](config/scripture_frames.yml) supplies the defaults in biblical order. Manage texts under **Admin → Scripture frames**:

- **Add text:** enter Reference, Translation, and the required Text (up to 4,000 characters). Line breaks are preserved; Bible translation credits are automatic.
- For non-Scripture text, select **Other quotation** under Translation and enter **Author / source** and the quote. No Bible credit is attached.
- Edit or delete custom texts; enable or disable any text. Disabled texts remain previewable but do not appear in random frames or theme reveals.

Custom passages come first in biblical order, then quotations and defaults. **Preview** opens the reader-facing frame in your theme, without animation or a timer. Hover or focus a heading for plain text; select it to expand. Use text you have permission to reproduce.

**Custom texts are stored in the database and supplement, not change, the YAML catalog.** Texts and enable/disable choices persist across runs. Bundled texts cannot be edited or deleted. The six theme passages start disabled; enable them in Admin to use them in theme reveals and random frames. Custom texts require migration `20260101000027`.

**TODO:** Add [YouVersion API](https://developers.youversion.com/) lookup by reference and translation, with server-side credentials and required licensing and attribution.

Hosts can optionally replace the default catalog:

```ruby
config.scripture_frames_path = Rails.root.join('config/bible270_scripture_frames.yml')
```

Use the bundled format: entries with a unique slug `id`, `reference`, `translation`, `text`, and optional `attribution`. Keep one consistent credit per translation. Catalog translations join the built-in Admin choices. Keep the bundled passage IDs for any theme reveals you want to retain. Invalid or unreadable catalogs fall back to the bundled defaults.

Custom layouts that include the header must also render the shared styles and this partial once near the end of `<body>`:

```erb
<%= render "bible270/shared/scripture_frame_ui" %>
```

## Themes

Choose **Papyrus**, **Meadow**, or **Ocean** for light themes; **Cedar**, **Forest**, or **Moonlight** for dark themes; or **System** to follow the device (Papyrus/Cedar). System is the default for visitors and new readers.

Signed-in readers can choose a theme beside the app title or under **Profile → Theme**. Header, Profile, and Admin selections save immediately with JavaScript; without it, use Save. Older installations need migration `20260101000023`; see [Upgrading](#upgrading).

Each theme hides a Scripture. Hover over, tap, or use Enter on a theme detail to reveal it. On compact screens, the seal, flower, shell, and pool sit below the content. Hidden passages use the [same catalog and Admin controls](#scripture-frame) as other frames.

![Papyrus](images/papyrus.png "Papyrus")
![Meadow](images/meadow.png "Meadow")
![Ocean](images/ocean.png "Ocean")
![Cedar](images/cedar.png "Cedar")
![Forest](images/forest.png "Forest")
![Moonlight](images/moonlight.png "Moonlight")

Custom layouts must render the shared styles and set the `.b270` element's `data-display-mode` to `current_reader&.effective_display_mode || 'system'`. For hidden Scriptures, also render `bible270/shared/theme_scenery`, `bible270/shared/theme_passage_rail`, and `bible270/shared/theme_passages`.

## Start dates

The plan can be **undated** (day numbers only) or **dated**:

```ruby
config.start_date = Date.new(2026, 9, 6) # Date, Time, or "YYYY-MM-DD"; nil = no shared date
config.allow_reader_start_date = true
```

| `start_date` | `allow_reader_start_date` | Behavior |
|---|---|---|
| nil | true *(default)* | Personal start date set on first check-off; admins can adjust it |
| a date | true | Shared date unless an admin assigns a personal date |
| a date | false | Shared date for everyone; stored personal dates ignored |
| nil | false | Fully undated |

Dated active plans show dates, a **Today** badge, and “Go to today.” Admins can override the shared `config.start_date` without deploying, reset it, or adjust personal calendars. Changes immediately shift dates, Today, and reminders for affected active readers. **Check-offs and reflections stay tied to day numbers.** Archives keep their frozen calendar (including undated ones), with no Today marker; later date or calendar-setting changes do not affect them. Changing the start date does not [start a new run](#runs-and-alumni).

Date helpers work without Rails:

```ruby
Bible270::Plan.date_for(1, "2026-09-06")          # => Sun, 06 Sep 2026
Bible270::Plan.end_date_for("2026-09-06")         # => Wed, 02 Jun 2027 (day 270)
Bible270::Plan.day_for(Date.current, start)       # clamped to 1..270
Bible270::Plan.day_for(date, start, clamp: false) # may return -3 or 271
Bible270::Plan.before_start?(date, start)
```

## Daily reading reminders

Reminders require host enablement and reader opt-in; both default to off. Profile offers quarter-hour times (default `08:00`), preserving older off-quarter choices until changed. Times use the **plan's time zone**, shown in Profile, not the device's.

```ruby
# config/initializers/bible270.rb
Bible270.configure do |config|
  config.daily_reminders = true
  config.mailer_from = "no-reply@yourdomain.com"
  config.mailer_host = "yourdomain.com" # day/profile links
  # config.time_zone = "America/Los_Angeles" # nil follows the server's clock
end
```

Install the reminder migration (`20260101000016`) via [Upgrading](#upgrading). Bible270 does **not** install a scheduler. Run this task every 15 minutes using your host's cron, platform scheduler, or recurring-job system:

```bash
bin/rails bible270:reminders:send
```

For cron, run `crontab -e` as the application account and use absolute paths:

```cron
*/15 * * * * cd /absolute/path/to/application && RAILS_ENV=production bin/rails bible270:reminders:send >> /absolute/path/to/application/log/bible270-reminders.log 2>&1
```

For Docker Compose, use `pwd` in the Compose directory and `command -v docker` to find the paths. Run cron as an account with Docker access:

```cron
*/15 * * * * cd /absolute/path/to/application && /usr/bin/docker compose exec -T rails bin/rails bible270:reminders:send >> /absolute/path/to/application/log/bible270-reminders.log 2>&1
```

`-T` disables the interactive terminal that cron cannot provide. Verify with `crontab -l` and check the log after the next interval. **Run one scheduler per database**, not one per web container.

The task uses `deliver_now` on the first run at or after the chosen local time, recording the sent date only after success. It skips alumni, already-sent dates, undated or out-of-range calendars, completed days, blank emails, and readers not opted in. Failures are logged without stopping other deliveries; each run prints a delivered count.

## Avatar optimization

Readers without a photo see a dismissible reminder on the plan home page at most once a week per browser. **OK** opens the picture upload field in Profile.

Profile and Admin uploads produce a **256×256 static WebP at quality 85**: auto-oriented, center-cropped, converted to sRGB, and stripped of thumbnail metadata. Transparency is preserved; animations use the first frame and small images are upscaled. Actual image data is validated, regardless of filename or declared type.

Limits are **2 MiB** by default (`config.avatar_max_bytes`) and **40 million pixels** in the selected frame/container canvas. The pixel limit bounds dimensions, not total processor memory. Processing or storage failure leaves the previous picture and profile details unchanged.

The original, **including its metadata**, stays in `avatar`; `avatar_thumbnail` holds the display image. This allows reprocessing, not picture history: storage grows even as downloads shrink. Replacing or removing a picture detaches the old pair; **keep Active Job workers running** for purge jobs. No migration is needed if Active Storage is installed.

On desktop, hover over an avatar for **3 seconds** to preview the uncropped original, fitted to the viewport with a 200 ms fade. The original is fetched on demand; touch behavior is unchanged.

### Backfill existing uploads

Existing uploads display their originals until optimized. Run from the **host Rails app** with its normal database/storage credentials and the appropriate environment. Back up the database and storage before a production backfill.

```sh
# Metadata-only preview: no downloads or attachment changes
RAILS_ENV=production bundle exec rake bible270:avatars:optimize DRY_RUN=1

# Process sequentially in bounded batches
RAILS_ENV=production bundle exec rake bible270:avatars:optimize BATCH_SIZE=100

# Rebuild current thumbnails from retained originals
RAILS_ENV=production bundle exec rake bible270:avatars:optimize FORCE=1
```

- Skips current thumbnails, protects concurrent avatar changes, and continues after failures, exiting nonzero if any fail. Fix files, limits, storage access, or processor dependencies, then rerun.
- Reports reader IDs, counts, and original/optimized **display-byte totals**, not storage savings.
- `BATCH_SIZE` defaults to 100 (range: 1–1000). Dry-run checks eligibility, not file availability or decodability.
- Reads originals and writes thumbnails; remote storage may incur request/transfer costs. Provider avatars and unrelated host attachments are untouched.

Host uploads should use `reader.attach_avatar(upload)` or `Bible270::AvatarImages.update!(reader, attributes, upload: upload)`; direct attachment bypasses optimization. **Run uploads and backfills outside caller-owned database transactions** to avoid orphaned files after rollback. Failed cleanup retains unattached blob records and storage keys for retry; use logged blob IDs in host cleanup.

## Configuration reference

Common settings (example sender and host values must be replaced):

```ruby
Bible270.configure do |config|
  config.mount_at = "/daily-bread"
  config.app_name = "Daily Bread"
  config.tagline = "A 270-day journey through Scripture"
  config.admin_emails = %w[andrew@example.org] # Site-admins

  config.start_date = nil                  # no shared calendar by default
  config.allow_reader_start_date = true
  config.time_zone = nil                   # server clock, or a named zone
  config.daily_reminders = false           # schedule reminders:send separately
  config.mention_notifications = true      # readers choose notification scope
  config.mailer_host = "example.com"       # reminder/notice links

  config.parent_controller = "ActionController::Base" # or "::ApplicationController"
  config.layout = "bible270/application"

  config.email_sign_in = true
  config.mailer_from = "no-reply@example.com"
  config.email_sign_in_ttl = 20 * 60
  config.email_sign_in_ask_name = true
  config.email_sign_in_require_name = true
  config.omniauth_providers = [:github]
  config.omniauth_path_prefix = nil         # derive "<mount_at>/auth"
  config.current_reader_resolver = nil      # bridge host authentication
  config.require_sign_in_to_participate = true
  config.remember_for = 365 * 24 * 60 * 60   # seconds; nil/0 = session only

  config.after_sign_in_path = nil           # plan root
  config.after_sign_out_path = nil
  config.avatar_max_bytes = 2 * 1024 * 1024
  config.bible_version = "NKJV"
end
```

See [Authentication](#authentication), [Tuning the plan](#tuning-the-plan), and [`Configuration`](lib/bible270/configuration.rb) for additional options.

### Footer

Replace the engine's plan note with a host partial or HTML, or disable it:

```ruby
config.footer_partial = 'shared/footer' # app/views/shared/_footer.html.erb
# Alternatives:
config.footer_html = '<p>&copy; 2026 …</p>'
config.footer = false
```

To include both the engine note and your footer:

```ruby
config.footer_placement = :after   # engine, then yours
config.footer_placement = :before  # yours, then engine
config.footer_placement = :replace # default
```

Host partials can use host view paths, but engine controllers do not automatically include host helpers. If needed, add `helper ::ApplicationHelper` to the engine controller or keep the partial self-contained.

### Favicon

The engine layout uses an inline SVG loaf favicon, with no asset-pipeline setup:

```ruby
config.favicon = nil                  # built-in loaf (default)
config.favicon = '/icons/my-icon.svg'  # custom
config.favicon = false                # omit the engine's favicon
```

For a custom layout, add `<%= b270_favicon_tag %>` to `<head>`.

### Scripture links and popups

References link to **Bible.com** by default. Readers and admins can select **Bible Gateway** or **Blue Letter Bible** in reader preferences. Bible.com opens whole chapters. Scripture links reuse one browser tab; Ctrl/Cmd-click, middle-click, or the context menu can open additional tabs.

Original-language options exclude Bible Gateway:

| Option | Bible.com | Blue Letter Bible |
|---|---|---|
| `HEB/GRK` | WLC Old Testament; THGNT New Testament | WLC Old Testament; mGNT New Testament |
| `ALLGRK` | GRCBRENT Old Testament; THGNT New Testament | mGNT/LXX route for all tracks |

[Blue Letter Bible ScriptTagger](https://www.blueletterbible.org/webtools/BLB_ScriptTagger.cfm) adds Scripture-reference hover popups to reflections and replies, using the reader's translation or the site default. `HEB/GRK` and `ALLGRK` select languages by testament. The engine layout loads it automatically; custom layouts should render this once near the end of `<body>`:

```erb
<%= render "bible270/shared/scripture_popups" %>
```

ScriptTagger loads remote JavaScript and CSS. Add `https://www.blueletterbible.org` to existing CSP **`script-src`** and **`style-src`** directives. Page loads share the visitor's IP address and request metadata with BLB; hovering also sends the reference and selected translation.

## With ComfortableMediaSurfer

Mount the engine and add a CMS navigation link to use its own themed pages. To use your host's header and footer, set `config.parent_controller = "::ApplicationController"` and `config.layout = "layouts/application"`. Include the shared styles, theme attribute, and script partials described above when supplying a custom layout.

## Data model

| Table | Holds |
|-------|-------|
| `bible270_readers` | Identity, provider/uid or polymorphic owner, personal start date, preferences, and persistent `admin` boolean |
| `bible270_plan_runs` | Current-run marker, shared start date, and archive timestamp |
| `bible270_participations` | One row per reader, run, and attempt; holds the schedule, status, and dates |
| `bible270_checkoffs` | Reader and participation references; one row per participation/day/track/part, protected by a unique index |
| `bible270_comments` | Reflections and replies with their original schedule and passages |
| `bible270_likes` | Reader likes on comments |
| `bible270_settings` | Current shared-date override, enrollment state, and administrative settings |
| `bible270_scripture_frames` | Admin-added passages, translation credits, and enabled status; shared across runs |
| `bible270_sign_in_tokens` | Email, token digest, expiry, and consumption time |

A day is complete when all its assigned readings are checked off. Progress uses one attempt at a time. Reflections, replies, and likes stay shared across plans and groups. **Progress and visible reflections are public.**

## Routes (inside the mount point)

Selected reader routes; see [`config/routes.rb`](config/routes.rb) for the full list, including Admin and Profile actions.

```text
GET    /                              days#index
GET    /day/:day                      days#show
POST   /day/:day/toggle/:track/:part   checkoffs#toggle
POST   /day/:day/toggle/:track         checkoffs#toggle (first part)
POST   /day/:day/comments              comments#create
GET    /reflections                   comments#index
POST   /comments/preview              comments#preview
PATCH  /comments/:id                  comments#update
DELETE /comments/:id                  comments#destroy
POST   /comments/:id/like             likes#toggle
GET    /community                     readers#index
GET    /mention-suggestions           readers#mention_suggestions (signed-in JSON)
GET    /scripture-frame               scripture_frames#show (public JSON)
GET    /readers/:id                    readers#show
GET    /progress                      readers#progress
GET    /sign_in                       sessions#new
POST   /sign_in/email                 sessions#email_link
GET    /sign_in/email/:token          sessions#email_callback
GET    /auth/:provider/callback       sessions#create
POST   /auth/:provider/callback       sessions#create
GET    /auth/failure                   sessions#failure
DELETE /sign_out                      sessions#destroy

POST   <mount>/auth/:provider         OmniAuth middleware, not the engine
```

## Tuning the plan

Prefer host configuration to editing the gem. Break points list the **last verse of each reading except the final one**; `[]` keeps a chapter whole:

```ruby
config.chapter_breaks = {
  'Luke 1' => [25, 56],        # 1–25, 26–56, 57–80
  'Psalm 78' => [20, 39, 55]   # 1–20, 21–39, 40–55, 56–72
}
config.chapter_breaks_path = Rails.root.join('config/bible270_breaks.yml')
```

```yaml
# config/bible270_breaks.yml — re-read when changed
Psalm 35: []
Psalm 78: [20, 39, 55]
```

Precedence is built-in `CHAPTER_BREAKS`, then `config.chapter_breaks`, then YAML. Ruby keys may also be arrays such as `['Luke', 1]`. Explicit breaks override default division rules, including Psalm 119's sections.

| `Bible270::Plan` constant | Default | Purpose |
|---|---|---|
| `DAYS` | `270` | Plan length |
| `PSALM_WHOLE_MAX_VERSES` | `25` | Keep shorter psalms whole unless explicitly overridden |
| `PSALM_119_SECTION_SIZE` | `16` | Default verses per Psalm 119 section |
| `CHAPTER_BREAKS` | Built-in chapter map | Selected breaks and whole-chapter overrides |

For New Testament and Psalms/Proverbs, explicit breaks fix a chapter's reading count; other chapters divide by verse load to fill remaining days, using equal parts. Psalms/Proverbs reserves the final day for Psalm 1.

Breaks must be ascending, distinct, and inside the chapter; invalid entries or too many pinned readings raise `ArgumentError`. Cached results refresh when breaks change. No schedule migration is needed, but **changed assignments do not remap check-offs or reflections**. Test custom schedules before using them with an active group.

## Scaling

Community pages calculate completed days from grouped check-offs in Ruby. For large groups, profile this first; a cached `days_completed` counter on `Reader`, updated after check-off commits, is one possible optimization.

## Troubleshooting

**404 on the provider callback**

Match OmniAuth's `path_prefix` and the registered callback URL to the mount. Use `Bible270.config.auth_path_prefix` and check [initializer load order](#mount-point).

**Sign-in button does nothing, or `OmniAuth::AuthenticityError`**

Custom controls must POST with a CSRF token; use `button_to`. Confirm `omniauth-rails_csrf_protection` is bundled.

**No email arrives**

Check Action Mailer settings, an accepted `mailer_from`, and logs. Sign-in uses `deliver_now` unless `email_sign_in_deliver_later` is enabled; then check the Active Job worker too. Delivery errors are hidden from readers to avoid revealing accounts.

**“That link has expired or was already used”**

Request a fresh link. Links are single-use and expire after 20 minutes by default. Mail scanners or preview bots can consume them early; investigate prefetching if it recurs. Increasing `email_sign_in_ttl` helps only with expiry, not consumed links.

**Custom layout is unstyled**

Add `<%= render "bible270/shared/styles" %>` to `<head>`, or style the `b270-*` classes yourself. Also include the theme attribute and shared scripts required by the features you use.

## Development

```bash
bundle install
bundle exec rake test
node --test test/javascript/*.cjs
bundle exec rubocop --cache false
```

`rake test` uses up to 16 CPU-aware workers and writes coverage to `coverage/index.html`. Tests share setup in `test/support`; libvips uses one thread per worker to avoid CPU contention.

Scripture behavior tests use `test/fixtures/scripture_frames.yml`. Separate tests validate the bundled catalog without fixing its size or contents; routine passage edits need no fixture updates.

Use `PARALLEL_WORKERS=4 bundle exec rake test` to limit CPU/memory use, or `bundle exec rake test:serial` for serial coverage. `VIPS_CONCURRENCY` overrides image-processing threads. Logs keep warnings and errors in `test/dummy/log/test-*.log`; `TEST_LOG_LEVEL=debug` adds request/SQL details and `TEST_ERROR_PAGES=1` enables developer error pages. Unexpected errors still raise.

JavaScript tests require **Node.js 22+**. Chromium layout checks run when a browser is available (`CHROME_BIN` selects it). Video tests do not contact YouTube; check live playback and host CSP separately.

CI also checks completion rendering in mobile and desktop WebKit. To run that check locally:

```bash
npm install --prefix tmp/browser-tests --no-save --no-package-lock playwright@1.65.0
tmp/browser-tests/node_modules/.bin/playwright install --with-deps webkit
NODE_PATH=./tmp/browser-tests/node_modules B270_WEBKIT_TESTS=1 node --test test/javascript/day_completion_webkit_test.cjs
```

### Get an email link for local testing

From the host app's console (`bin/rails console`):

```ruby
_record, raw = Bible270::SignInToken.issue!("John.Smith@example.com")
Bible270::Engine.routes.url_helpers.email_sign_in_url(token: raw, host: "localhost:3333")
```

Use your local host/port. If `raw` is nil, the address is invalid or rate-limited; no link was issued.

## Contributing

Report bugs or open pull requests at <https://github.com/avonderluft/bible270>.

Fork, clone, and branch from `main` (`git checkout -b my-feature`). Add tests, run the [development checks](#development), and open a pull request against `main` explaining the change.

- Keep plan logic independent of Rails.
- Pin exact expected references in tests for schedule changes.
- Prefix new CSS classes and helpers with `b270`.
- Record user-visible changes in `CHANGELOG.md`.

## License

[MIT-LICENSE](./MIT-LICENSE).
