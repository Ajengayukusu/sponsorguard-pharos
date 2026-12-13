# Second example app: sponsored check-in bot

A minimal independent consumer of SponsorGuard, built only on
`client/sponsorguard-client.mjs`. It previews three senders against the
deployed guard read-only and prints the named decision for each, proving a
second application can adopt the policy sponsor without touching contract
code or holding any key.

Run: `node examples/second-app/checkin-bot.mjs`
