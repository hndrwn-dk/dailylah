# Incident response

What to do when a key may be exposed, traffic looks wrong, or data DailyLah shows or handles may
have been changed or seen by someone who should not. Keep details out of public issues, pull
requests and commit messages: this repository is public.

## Who

| Role | Who |
| --- | --- |
| Decides (switch off, rotate, tell people) | The owner, Tursina Labs |
| Contact for reports and questions | support@tursinalabs.com, "Security" in the subject ([SECURITY.md](../SECURITY.md)) |
| LTA DataMall | The **Contact Us** page of the DataMall portal (datamall.lta.gov.sg) |
| Other services | The support page of the provider: Render, GitHub, Vercel, Upstash, Neon, Google Play, OneMap, URA, data.gov.sg, Geoapify |

An AI agent or contributor who notices something tells the owner privately and changes no key.

## Signs to look at

| Where | What |
| --- | --- |
| Render > the service > Logs | `DataMall refused N calls in a row`: the account key no longer works, or too many calls. `DataMall requests turned away since the last report`: many uncached requests from one client (`client share`) or from all together (`per second`); counts only, at most one line a minute. `poll ... failed` for the same source again and again |
| Render > Metrics; Upstash > Usage | Requests, bandwidth or Redis commands far above a normal day |
| GitHub > Security | Secret scanning, Dependabot and code scanning alerts |
| GitHub > Settings > Security log; Actions | Sign-ins, keys, workflow runs or changes nobody made |
| Email | Notices from LTA or a provider. Open the portal by typing its address, not from a link in the email |

## First hour

1. **Write down** when it was noticed, what was seen and every step taken, in private notes.
2. **Contain** with the smallest step that stops it (next sections).
3. **Keep the evidence**: download the Render logs for the period before they expire. They hold
   network addresses: keep them private and delete them when the incident is closed.
4. **Find out** what was reachable: which key, since when, what it can do, and whether any
   personal data was involved.

## The LTA account key

The key is in two places only: `LTA_ACCOUNT_KEY` on Render and the GitHub Actions secret with the
same name. It is never in the app, the website or this repository.

**Rotate it** (always when it may have been seen by anyone else, also if it was removed again):
1. DataMall portal > Contact Us: say that the account key may be exposed, ask to revoke it and to
   issue a new one. Never write the key itself in the message.
2. Render > the service > Environment > `LTA_ACCOUNT_KEY` > the new key > Save and deploy.
3. GitHub > Settings > Secrets and variables > Actions > `LTA_ACCOUNT_KEY` > Update.
4. Check: a bus stop in the app shows arrivals, the Render log has no `DataMall refused` line, and
   Actions > data > Run workflow is green.
5. Ask LTA to confirm that the old key no longer works.

**Turn off LTA calls** (while waiting for a new key, or when LTA asks): Render > Environment >
delete `LTA_ACCOUNT_KEY` > Save and deploy. The server then asks DataMall nothing; live bus, train,
crowd, lift, EV, taxi and car park answers are 503 (some cached ones last up to 15 minutes) and the
app shows them as unavailable. For the daily build: Actions > data > "..." > Disable workflow;
yesterday's published data stays. Setting the key and enabling the workflow turns both on again.

## Other keys and access

- Any other upstream key or login: make a new one at the provider, replace it on Render and in the
  GitHub secrets ([DEPLOY.md](DEPLOY.md) "Secrets"), then revoke the old one.
- QStash signing keys: roll them in the Upstash console and update both on Render.
- Redis or Neon: reset the password in the console and update the URL on Render.
- An account (GitHub, Render, Vercel, Upstash, Google, DataMall): change the password, sign out all
  sessions, check two-factor authentication and recovery options, remove unknown keys and apps.
- A production release: set `AUTO_PROMOTE` and `AUTO_ROLLOUT` to `off`, halt the rollout in Play
  Console ([QA.md](QA.md)).
- Wrong data on the website: Vercel > Deployments > an earlier one > Instant Rollback, then find
  out how it got there.

## Telling people

The owner decides, with facts, not guesses.
- **LTA**: at once when the DataMall key or data from DataMall is involved.
- **Users**: when something they rely on was wrong or exposed, or when they need to do something
  (an update, for example). Say what happened, what it means for them and what was done.
- **PDPC** (Personal Data Protection Commission): DailyLah has no accounts and keeps saved places on
  the phone, so most incidents hold no personal data. If personal data may be involved, assess it
  without delay (within 30 days). A breach that is likely to cause significant harm, or that
  affects 500 people or more, is notified to PDPC within 3 calendar days of that assessment, and
  to the people affected when significant harm is likely. Check the current rules on pdpc.gov.sg.

## Afterwards

Close it when the cause is fixed, the old key is refused and a day of logs looks normal. Write down
the cause, what was done and what would have shown it earlier, in the private security notes. Fix the
cause with a normal pull request, in neutral words.

Twice a year: check that two-factor authentication is on for every account above, that only the
owner has access to them, and that the steps on this page still match the dashboards.
