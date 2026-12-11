# Public links: scope and setup

A public link turns one note into a web page that anyone with the address can open, with no
Emerson and no account. It runs in your own AWS account. Emerson never sends your notes to
anyone else's server. Nothing here is deployed yet. This file covers what is built, what is
not, the risks, and the exact steps to set up AWS.

## How it works

1. In Emerson you choose Share > Public Link on a note. Emerson makes one HTML file: the note,
   its pictures (shrunk to fit and embedded), and optionally its sub-notes.
2. With a password, the page is scrambled before it leaves your device (AES-GCM, key made from
   the password with PBKDF2, 210,000 rounds). Opening the link asks for the password in the page.
   The server never sees the words.
3. Emerson uploads the file with a secret to a small function (Lambda). The function checks the
   secret and puts the file in a private S3 bucket at a 22-character random name.
4. CloudFront (Amazon's CDN) is the only thing allowed to read the bucket, so the link is
   `https://<something>.cloudfront.net/p/<22 random characters>`. Pages carry
   `noindex, nofollow` so search engines are asked to stay away.
5. Update replaces the file at the same address. Stop Sharing deletes it, and the link stops working.
6. That a note is shared is recorded in the note's header (`shared: <id>`), so it syncs to your
   other devices, and each device can show the link and stop sharing.

## What is built

- Page maker with light, dark and "match viewer" looks, the note's font, tasks, callouts and
  pictures: `Sources/WebPage.swift`.
- Password lock: `WebPage.locked`. The lock was checked against node's own WebCrypto.
- Upload, take-down, keychain storage of the setup, and the link: `Sources/WebShare.swift`,
  `WebShareStore.swift`.
- Mac share panel and Settings (`PublicLinkViews.swift`, `PublicLinkSettings.swift`) and the
  iPhone and iPad share screen (`iOS/Sources/ShareLink.swift`).
- AWS stack: `template.json` (bucket, CloudFront, small function, permissions) and `deploy.sh`.

## Fixed on 2026-12-06 (before anything was deployed)

- The function ran on Node.js 20, which AWS stopped supporting on April 30, 2026. `template.json`
  now uses `nodejs24.x`, supported until 2028
  ([AWS runtime table](https://docs.aws.amazon.com/lambda/latest/dg/lambda-runtimes.html)).
- `deploy.sh` printed three loose values, but Emerson's Settings wants one pasted "setup code".
  It now prints that code (the two addresses and the secret, packed the way the app reads it).
  The packing was checked against the app's expected shape.

## What has not been tried

Nothing has met a real AWS account, so expect a first-run fix or two:

- The whole stack deploying. The template was written from AWS's documentation, not run. The
  function's two permissions follow AWS's current rule for public function URLs (both
  `InvokeFunctionUrl` and `InvokeFunction`, the second marked as via URL).
- An upload through the real function, and a page opening through CloudFront.
- The 5.5 MB size limit (Lambda's request limit is about 6 MB). Notes with many pictures may
  hit it. The error then says so.
- Delete: what a visitor sees after Stop Sharing (CloudFront normally answers 403 for a missing file).
- The iPhone and iPad share screens, and pasting the setup code on each device.

## Limits, on purpose or for now

- Anyone with the address can read the page. 22 random characters is hard to guess, but it is
  not a login. Use the password lock for anything sensitive. A weak password can be guessed
  offline by someone who has the link, since the scrambled page is public.
- Updating is manual (the Update button). A note you edit later does not change its page.
- No expiry, no list of everything shared, no view counts, no custom domain.
- Deleting a note does not take down its page. Stop Sharing first. (To be confirmed in the app.)
- The secret in the setup code lets anyone publish into your bucket, so treat the code like a
  password: keep it in 1Password and never paste it into chat or a note.

## Cost

Pennies or nothing: S3 storage for a few small files, CloudFront and Lambda are inside AWS's
free allowances for this use. Set a budget alert anyway (step 2 below).

## Setup, step by step (about 30 minutes, mostly waiting)

You do these in your own terminal and the AWS website. Nothing here asks you to share a key in chat.

### 1. Make a deploy user in AWS

You only need it for the setup. The finished hosting does not use it.

1. Sign in at https://console.aws.amazon.com (use your regular account, not the root login if
   you can avoid it).
2. Open IAM > Users > Create user. Name it `emerson-deployer`. Do not give it console access.
3. Permissions: choose "Attach policies directly", then **either**:
   - `AdministratorAccess`, the simple way for your own account, and you delete the user after, **or**
   - a narrower policy: create a policy from the JSON below and attach that.

```json
{
  "Version": "2012-10-17",
  "Statement": [
    { "Effect": "Allow",
      "Action": ["cloudformation:*", "s3:*", "cloudfront:*", "lambda:*"],
      "Resource": "*" },
    { "Effect": "Allow",
      "Action": ["iam:CreateRole", "iam:DeleteRole", "iam:GetRole", "iam:PassRole", "iam:TagRole",
                 "iam:PutRolePolicy", "iam:DeleteRolePolicy", "iam:GetRolePolicy",
                 "iam:AttachRolePolicy", "iam:DetachRolePolicy"],
      "Resource": "arn:aws:iam::*:role/emerson-share-*" }
  ]
}
```

4. Open the new user > Security credentials > Create access key > "Command Line Interface".
   Keep that page open. You will type the two values into your terminal in step 4, and nowhere else.

### 2. Set a budget alert

Billing and Cost Management > Budgets > Create budget > "Zero spend" or a monthly budget of $5.
Give it your email. This is cheap insurance, not an expected cost.

### 3. Install the AWS command line

```bash
brew install awscli
```

### 4. Give it the deploy user's key

```bash
aws configure --profile emerson
```

It asks for the access key id, the secret key, a region (type `us-east-1`) and an output format
(press Return). Then check it works:

```bash
aws --profile emerson sts get-caller-identity
```

It should print your account number and `emerson-deployer`.

### 5. Deploy

```bash
cd ~/Projects/emerson
sh Share/deploy.sh emerson us-east-1
```

CloudFront takes 5 to 10 minutes to create. At the end it prints the page address, the publish
address, and a line starting `emerson-share:`. That line is the setup code. Copy the whole line,
and save it in 1Password straight away: it contains the secret, and the script cannot show it
again if you lose it (it can only make a new one).

### 6. Put the code in Emerson, on each device

1. Mac: Settings > Public links > paste the code > Save.
2. iPhone and iPad: Settings > Public links > paste the same code > Save. Universal Clipboard
   (copy on the Mac, paste on the phone) works, or paste it from 1Password.

### 7. Try it

1. Make a throwaway note with a picture, a task and a sub-note. Share > Public Link > Create Link.
2. Open the link in a private browser window. Check the text, the picture and light or dark.
3. Make a second link with a password. Open it, check it asks, and try a wrong password.
4. Change the note, press Update, reload the link, and see the change.
5. Press Stop Sharing, reload the link. It should stop working.
6. On the iPhone, open the shared note and check that it shows the link and Stop Sharing.

### 7b. If something fails

- "The server didn't accept the secret": the code on that device is old or mistyped. Paste again.
- "Couldn't reach the server": the publish address was cut short when pasting. Paste the code again.
- A stack that fails to create shows its reason at
  CloudFormation > Stacks > `emerson-share` > Events. Send me that text (not the code).
  The template is untested, so expect that this is where a first fix would be.

### 8. Close the door you opened

Back in IAM, open `emerson-deployer` > Security credentials and delete its access key, or delete
the user. The hosting keeps working without it. To change anything later, make a new key.

### 9. Taking it all down (only if you want to)

The bucket has to be emptied first, or the delete stops:

```bash
BUCKET=$(aws --profile emerson cloudformation describe-stack-resource --stack-name emerson-share \
  --logical-resource-id Pages --query StackResourceDetail.PhysicalResourceId --output text)
aws --profile emerson s3 rm "s3://$BUCKET" --recursive
aws --profile emerson cloudformation delete-stack --stack-name emerson-share
```

Every link made so far stops working. Then use Settings > Public links > Remove the Setup on each device.

### Changing the secret

Run `sh Share/deploy.sh emerson us-east-1` again without `EMERSON_PUBLISH_TOKEN` set. It makes a
new secret and a new code. Paste the new code on each device. The old code stops working.
Existing page links keep working, since they do not depend on the secret.

## Possible next steps

- A custom address such as `notes.yourdomain.com` (needs a certificate and a DNS record).
- Update the page on its own whenever you save the note.
- Expiry dates, a list of what is shared, and taking the page down when the note is deleted.
- A "Shared" mark on notes in the side panel.
