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
aws --profile "$PROFILE" --region "$REGION" cloudformation describe-stacks --stack-name "$STACK" \
  --query 'Stacks[0].Outputs[].[OutputKey,OutputValue]' --output text
echo "Secret      $TOKEN"
echo
echo "Keep the secret: it lets anyone publish pages to your bucket. Re-run with"
echo "EMERSON_PUBLISH_TOKEN=<it> to update without changing it."
