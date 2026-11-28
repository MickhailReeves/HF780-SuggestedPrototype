# Catling Advocacy family portal (test version, with sign-in)

One static page (index.html) that works on GitHub Pages. Parents send the intake form first, with no account. After the intake they can request an account. Amy approves or denies each request, and only approved families see their own answers and files. An admin account (Amy) sees every family.

The page talks to a Supabase project (database, sign-in and private file storage). The database rules are in supabase-setup.sql. The page already points at the test project.

## Put it on GitHub Pages
1. Create a GitHub repository. Upload index.html, amy.jpg and README.md.
2. In the repository, open Settings, then Pages. Choose "Deploy from a branch", pick main and the root folder, and save.
3. Wait a minute or two. GitHub shows the site address.

## Tell Supabase the site address (needed for password reset links)
In the Supabase dashboard, open Authentication, then URL Configuration. Set "Site URL" to the GitHub Pages address. Add the same address under "Redirect URLs".

## Confirmation emails
New accounts must confirm their email by default. Supabase's built-in email sender only sends a few emails per hour, which is too slow for a user test. For testing, turn off "Confirm email" under Authentication, then Providers, then Email. Turn it back on for real use, with a proper email sender.

## Make Amy an admin
1. Amy opens the site and requests an account like any parent. (Her request waits, which is fine.)
2. In the Supabase dashboard, open the SQL Editor and run (with her email):
   update public.profiles set role = 'admin', status = 'approved' where email = 'amy@example.com';
3. She signs in. An "Admin" link appears.
Nobody can make themselves an admin from the website. Only this step does it.

## Account requests and emails
- The intake and the account request are one request. A person can only ask for an account after sending an intake, so Amy reads the intake and decides on both at once. The person cannot sign in or see anything until she approves. If she denies it, both the intake and the account are turned down, and the person sees her reason when they try to sign in and gets it by email.
- Amy decides on the Admin page, under "Intakes and account requests," with the full intake shown on each request. Approve asks "Are you sure?" Deny opens a box where she must write a reason.
- Every message the site makes (new request to every admin, approved, denied) is saved in the database table email_outbox, and shown on the Admin page under "Email log." Until email is connected, they stay "Waiting to send."
- New request emails go to every account with the admin role. Right now that is the test admin (rls.admin at portal-test.invalid), which is not a real inbox. When Amy becomes admin, her email gets them too.

## Meeting requests and the calendar (Amy's view)
- When Amy is signed in, the menu hides "About Amy" and "Services" and shows "Meeting requests."
- That page has a month calendar, the requests waiting for an answer, and a list of coming meetings. Schedule picks a date, time and length, and warns if it overlaps another meeting. The meeting then shows on the calendar and the family gets an email with the time (in Eastern Time). Decline and Cancel meeting both need a note, which is emailed too. Families see the status on their own page.
- Each coming meeting has "Add to Google Calendar" and "Download .ics" buttons for a single meeting.

## Calendar link (keeps Amy's own calendar up to date)
The "Connect your own calendar" box on the Meeting requests page gives Amy a private link. She adds it once to Google Calendar, Apple Calendar or Outlook (the box has buttons and steps), and every meeting she schedules appears there by itself. This is a one-way link from the portal to her calendar. Her personal events do not show in the portal.
1. In Supabase, open Edge Functions and deploy supabase/functions/calendar-feed/index.ts (the test project already has it). Turn "Verify JWT" off for it, because calendar apps cannot sign in.
2. Run the meeting section of supabase-setup.sql, which makes the secret token.
3. If the link leaks, press "Make a new link" on the page. The old link stops working.
Google and other calendar apps refresh subscribed calendars every few hours, so new meetings can take a while to appear there. The link shows the parent's name, phone, email, which child it is about, how they will meet and the topic.

## Google Drive backup (Amy's view, Admin page)
The Admin page has "Back up case information." "Download a zip file" works right away. "Save to Google Drive" needs a one-time setup, because Google only lets a site save to Drive after the site's owner registers it:
1. Open console.cloud.google.com and create a project.
2. Open APIs and Services, then Library, and turn on "Google Drive API."
3. Open the OAuth consent screen (Google Auth Platform). Choose External, fill in the app name and Amy's email, and add the scope .../auth/drive.file. If Google keeps the app in "Testing," add Amy's Google email as a test user.
4. Open Credentials, then Create credentials, then OAuth client ID, type Web application. Under "Authorized JavaScript origins," add the site's address without a path (for example https://username.github.io).
5. Copy the Client ID and paste it into index.html on the line that says var GOOGLE_CLIENT_ID="".
Each backup makes a new folder in Amy's Drive named "Catling Advocacy backup" and the date, with a folder for each family (case information as a text file, and their files as they are). The site can only see folders it makes itself. These are private family records, so use a Google account that is only for the business.

## Loading, empty and error screens
Pages show grey placeholder blocks while data loads (they stop moving for people who ask their device to reduce motion). If the connection drops or the server fails, the page shows "No connection" or "We could not load..." with a **Try again** button, and a red bar appears at the top while the device is offline. If a sign-in expires, the visitor goes back to the sign-in page with a short message. Pages with nothing to show (no files, no events, no requests) explain what will appear and what to do next. An unknown web address shows a "We could not find that page" screen. In the preview, the yellow banner has a checkbox that simulates a connection problem so you can see these screens.

## Plans for each child
In the Admin page, the **All families** table has a Plans column. Each child shows **Undecided** until Amy opens the family and picks a plan for that child (Light, Middle or Full). Two children in one family can have different plans. Parents see their child's plan at the top of that child's tab in My family files. Choosing Undecided again removes the plan. The setup SQL (last section) creates the `child_plans` table.

## Events and town halls
Amy's **Events** page lets her add a town hall, workshop or webinar with the date, time, length, how to join and details. She picks **Everyone** or one or more states (Massachusetts, Maine, New Hampshire, Vermont). When she clicks Submit, one email per matching approved family is queued, and the page asks the email function to send them right away. The event also appears on her calendar (Meeting requests page) and in her calendar link.

Parents see **Upcoming events**: a month calendar with their scheduled meetings (solid outline) and events for their state (dashed outline), plus a list with Add to Google Calendar and .ics buttons. A family's state comes from its intake, so families who chose "Not sure" only get events sent to Everyone.

The setup SQL (last section) creates the events table. The `send-queued-email` function sends up to 50 emails per run, so for a very large list press **Send waiting emails now** in the Admin page's email log again. Deleting an event removes it from calendars but does not recall emails already sent.

## Connect email (so the messages really send)
1. Make a free account at resend.com and verify the domain you want to send from. (Without a verified domain, Resend only delivers to the account owner's own address.)
2. In Supabase, open Edge Functions. The function send-queued-email is already deployed on the test project. For a new project, deploy supabase/functions/send-queued-email/index.ts from this package and turn "Verify JWT" off for it.
3. In Edge Functions, then Secrets, add RESEND_API_KEY (from Resend) and MAIL_FROM, for example: Catling Advocacy <portal@your-domain.org>
4. In the SQL Editor, tell the site its address (used for links in the emails):
   update public.app_settings set value = 'https://YOUR-GITHUB-PAGES-ADDRESS/' where key = 'site_url';
5. Leave "Confirm email" turned off in Supabase (Authentication, then Providers, then Email). Amy's approval is the check. If it stays on, new people also get Supabase's own confirmation email.
The page asks the function to send whenever a request or a decision happens. If an email shows "Failed" in the log, open the email_outbox table in Supabase to see the error.

## How intake and accounts fit together
- Anyone can send the intake form without signing in. This keeps the first step easy.
- The "Request an account" tab only opens after a parent has sent an intake from the same browser. It fills in their name and email. The intake and the account request are decided together.
- When the request is made, the intake that used the same email joins the account. Amy only sees it with the family once she approves. If the emails differ, Amy sees a notice on the request that no intake matched, and the intake appears under "Intakes without an account yet" on the admin page.
- Because the intake form is open to everyone, strangers or bots could send junk intakes. Intakes cannot be deleted from the site on purpose. To remove junk, open the Supabase dashboard, then Table Editor, then intake_forms, and delete the row there.

## Before real testers
- GitHub Pages sites are public on a free account. The page itself holds no family data. The data sits behind sign-in.
- The key in index.html is meant to be public. The database rules protect each family's data.
- Use made-up families only. Real special education records need a plan for privacy rules and a signed agreement with the service provider.
- The sample accounts (rls.parent1, rls.parent2, rls.admin and others at portal-test.invalid) can stay for user testing, because testers use made-up information. Delete them, and any test answers, before the official version goes live (Authentication, then Users).
- The contact log on "My family files" is not saved yet.

## Help page, attention strip, and search (added in the UX pass)

- **Help page.** A Help link in the footer opens short answers (getting started, no email, who sees files, meetings). Edit the text in the `view-help` section of `index.html`.
- **Needs your attention.** The top of Amy's Admin page counts account requests, meeting requests, children without a plan and emails waiting to send. "Send now" asks the email service to send the queue.
- **Family search and plan filter.** Amy can search families by name or email and filter by plan (including Undecided).
- **Plans.** Each child card shows "Last changed" and, right after saving, an Undo button. Once any child has a plan, the Services link is hidden from that parent's menu.
- **Events.** Amy can Edit an upcoming event, Preview the email, and Send a test to herself. Editing emails the families it was sent to an "Updated:" notice. Deleting an upcoming event emails a "Cancelled:" notice. The list shows how many emails were sent, are waiting, or failed. Who gets an event cannot be changed after it is created. All of these use the email queue, so they need Resend connected (see the email section above). The SQL for this is in `supabase-setup.sql` under "Events: edit, cancel notices, and test emails".
- **Error messages.** The page now says whether you are offline, the server had a problem, or you lack permission, each with a Try again button where it helps.
