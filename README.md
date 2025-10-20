# T2 Charge - Gym Tracking Backend

*"Never arrive at the gym with dead AirPods again"* 🎧⚡

A serverless AWS backend that automatically tracks your gym visits and reminds you to charge your AirPods after 5 cumulative hours of gym time.

## 💡 The Problem

You know the feeling: You leave your AirPods charging in your car, drive to the gym pumped for a great workout, grab your gear... and discover your AirPods are completely dead. No music, no podcasts, just the sound of your own heavy breathing and the gym's terrible playlist.

This system solves that by tracking your gym time automatically and sending iPhone notifications when you've accumulated 5 hours of gym time - the perfect reminder to charge those AirPods before your next session.

## 🚀 Built in ~2 Hours with Sourcegraph AMP

This entire system was "vibe coded" in about 2 hours using [Sourcegraph AMP](https://ampcode.com) - from conception to working production deployment. No searching Stack Overflow, no wrestling with AWS documentation, just describing what I wanted and watching it come to life.

AMP handled everything: architecting the serverless solution, writing the Terraform infrastructure, creating the Lambda function with proper error handling, debugging DynamoDB reserved keywords, setting up API Gateway, and even troubleshooting iOS Shortcuts integration. The future of coding is pretty wild.

## 🏗 Architecture

- **API Gateway HTTP API** → **Lambda (Python 3.12)** → **DynamoDB (on-demand)**
- **SSM Parameter Store** for Bearer token authentication
- **CloudWatch** monitoring with **SNS** email alerts
- **iPhone Shortcuts** for automatic geofence-based tracking

## 💰 Cost

Typically <$1/month outside AWS free tier for low usage.

## Deployment

### 1. Prerequisites

- AWS CLI configured with appropriate permissions
- Terraform >= 1.6.0

### 2. Generate Bearer Token

```bash
# Generate a secure token (save this for iPhone Shortcuts)
openssl rand -base64 32
```

### 3. Deploy Infrastructure

```bash
cd infra

# Initialize Terraform
terraform init

# Deploy (replace YOUR_EMAIL and the token)
terraform apply \
  -var='auth_token=your_generated_token_here' \
  -var='alarm_email=your.email@example.com'
```

Note the `http_api_endpoint` output - you'll need this for iPhone Shortcuts.

## 📱 iPhone Shortcuts Setup

The magic happens automatically through iPhone's location-based automations. Set up two Personal Automations:

### 🏃‍♂️ Arrive at Gym Automation

1. **Open Shortcuts app** → **Automation** → **+ (Create Personal Automation)**
2. **Location** → **Arrive** 
3. **Choose Location**: Search for and select your gym
4. **Next** → **Add Action** → **Web** → **Get Contents of URL**
5. **Configure the request**:
   - **URL**: `https://your-api-endpoint.amazonaws.com/gym_event`
   - **Method**: `POST`
   - **Headers**: Add `Authorization` with value `Bearer your-bearer-token`
   - **Request Body**: `{"event": "arrive"}`
6. **Next** → **Don't Ask Before Running** → **Done**

### 🚶‍♂️ Leave Gym Automation (The Important One!)

1. **Create Personal Automation** → **Location** → **Leave** → **[Your Gym]**
2. **Add Action** → **Web** → **Get Contents of URL**
3. **Configure the request** (same as arrive):
   - **URL**: `https://your-api-endpoint.amazonaws.com/gym_event`
   - **Method**: `POST` 
   - **Headers**: `Authorization: Bearer your-bearer-token`
   - **Request Body**: `{"event": "leave"}`

4. **Add the notification logic**:
   - **Add Action** → **Dictionary** → **Get Value for Key in Dictionary**
     - **Dictionary**: Contents of URL (from previous step)
     - **Key**: `should_notify`
   - **Add Action** → **Scripting** → **If**
     - **If**: [should_notify value from previous step]
     - **Condition**: **"is"** 
     - **Value**: `true` (Boolean type)
   - **Inside the If block** → **Add Action** → **Notification** → **Show Notification**
     - **Title**: `⚡ Charge your AirPods!`
     - **Body**: `You've hit 5 hours of gym time!`

5. **Next** → **Don't Ask Before Running** → **Done**

### 🔧 Key Setup Tips:
- **Use the exact URL** from your deployment output
- **Copy/paste the Bearer token** exactly (it's long!)
- **Set should_notify as Boolean type**, not text
- **Test both automations** by manually running them in the Shortcuts app first

## API Reference

### POST /gym_event

**Headers:**
- `Authorization: Bearer <token>`

**Body:**
```json
{
  "event": "arrive" | "leave",
  "timestamp": "2025-03-19T14:35:22Z",
  "device": "iPhone",
  "lat": 40.12345,
  "lon": -73.98765
}
```

**Response (200):**
```json
{
  "ok": true,
  "minutes_added": 42,
  "total_minutes": 275,
  "should_notify": false
}
```

## Monitoring

- CloudWatch logs: `/aws/lambda/gym-backend-prod-handler`
- Email alerts for Lambda errors
- DynamoDB tables in AWS Console:
  - `gym-backend-prod-state` (user totals)
  - `gym-backend-prod-sessions` (individual sessions)

## Configuration

Environment variables in Lambda:
- `THRESHOLD_MIN`: Minutes threshold for notification (default: 300)
- `RESET_AFTER_NOTIFY`: Reset counter after notification (default: true)
- `USER_ID`: Hardcoded user (default: "rob")

## 🧠 How It Works

1. **Arrive at gym** → iPhone detects location → API call logs arrival time
2. **Leave gym** → iPhone detects location → API calculates session duration 
3. **Time accumulates** across multiple gym visits in DynamoDB
4. **Hit 5 hours total?** → `should_notify: true` → iPhone shows notification
5. **Counter resets** automatically, cycle repeats

## 🗂 Project Structure

```
lambda/
└── app.py          # Lambda function code
infra/
├── main.tf         # Main Terraform configuration
├── variables.tf    # Input variables
├── outputs.tf      # Output values
```

## ✨ Features

- **🔒 Secure**: Bearer token authentication
- **💰 Cheap**: ~$1/month for typical usage
- **⚡ Fast**: Sub-second API response times
- **🔧 Reliable**: CloudWatch monitoring with email alerts
- **📱 Seamless**: Fully automated through iOS location services
- **🔁 Smart Reset**: Counter resets after each notification
- **🛡 Privacy-First**: Your data stays in your AWS account

## 🚀 Future Ideas

- **Multiple users**: JWT-based authentication
- **Custom thresholds**: Set your own notification timing
- **Workout types**: Track different activities separately  
- **Daily limits**: Prevent notification spam
- **Custom domain**: Prettier API endpoint
- **Workout streaks**: Track consecutive gym days

---

*Built with ❤️ and [Sourcegraph AMP](https://ampcode.com) - because life's too short to arrive at the gym with dead AirPods.*
