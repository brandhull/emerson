#!/bin/sh
# Sets up the hosting for Emerson's public links in your AWS account:
# a private S3 bucket behind CloudFront, and a small function the app uses to
# publish and stop sharing. Costs pennies a month. Run it yourself, with your
# AWS access; nothing here runs on its own.
#
#   sh Share/deploy.sh [aws-profile] [region]
#
# It prints the two addresses and the secret to type into Emerson's Settings.
# Remove everything again with:  aws cloudformation delete-stack --stack-name emerson-share
set -e
cd "$(dirname "$0")"
PROFILE="${1:-default}"
REGION="${2:-us-east-1}"
STACK=emerson-share
command -v aws >/dev/null || { echo "Install the AWS command line first: brew install awscli, then aws configure"; exit 1; }
TOKEN="${EMERSON_PUBLISH_TOKEN:-$(openssl rand -base64 36 | tr -d '/+=' | cut -c1-40)}"
aws --profile "$PROFILE" --region "$REGION" cloudformation deploy --stack-name "$STACK" \
  --template-file template.json --capabilities CAPABILITY_IAM \
  --parameter-overrides PublishToken="$TOKEN"
echo
out() {
  aws --profile "$PROFILE" --region "$REGION" cloudformation describe-stacks --stack-name "$STACK" \
    --query "Stacks[0].Outputs[?OutputKey=='$1'].OutputValue" --output text
}
BASE=$(out PageBase)
PUBLISH=$(out PublishUrl)
# The one thing to paste into Emerson's Settings (Mac, iPhone and iPad): the same
# "emerson-share:" text the app reads, made of the two addresses and the secret.
CODE="emerson-share:$(printf '{"publish":"%s","base":"%s","token":"%s"}' "$PUBLISH" "$BASE" "$TOKEN" | base64 | tr -d '\n')"
echo "Pages open at   $BASE"
echo "Publishing at   $PUBLISH"
echo
echo "Setup code (paste it into Emerson > Settings > Public links, on each device):"
echo
echo "$CODE"
echo
echo "Keep the code: it holds the secret that lets anyone publish pages to your bucket."
echo "Re-run with EMERSON_PUBLISH_TOKEN=<the secret> to update without changing it."
