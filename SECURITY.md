# Security policy

Chonk deletes files and sometimes asks for an administrator password, so problems in those areas matter most.

## Report a problem privately

Open the repository's **Security** tab and click **Report a vulnerability**. Please don't open a public issue until a fix is available.

Useful things to include:

- the Chonk version and macOS version
- the steps that cause the problem
- what was removed or changed, and what you expected
- the matching lines from `~/Library/Logs/chonk/operations.log`, with personal paths removed

## What to report here

- Chonk removes something you didn't select, or something on the protected list
- a cleanup continues when the protected list can't be read
- a file is replaced between the scan and the cleanup, and Chonk removes the wrong one
- a file name or path makes Chonk run a command, especially as an administrator
- Dry run changes files

Other bugs can go in a normal [issue](../../issues/new/choose).

## Supported versions

Only the latest release gets fixes.
