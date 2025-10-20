import json, os, uuid
import boto3
from datetime import datetime, timezone
from botocore.exceptions import ClientError

_token_cache = None

def _get_token():
    global _token_cache
    if _token_cache:
        return _token_cache
    ssm = boto3.client("ssm")
    AUTH_PARAM_NAME = os.environ["AUTH_PARAM_NAME"]
    resp = ssm.get_parameter(Name=AUTH_PARAM_NAME, WithDecryption=True)
    _token_cache = resp["Parameter"]["Value"]
    return _token_cache

def _iso_to_dt(iso_str):
    # Accept both ...Z and +00:00
    if iso_str.endswith("Z"):
        iso_str = iso_str[:-1] + "+00:00"
    return datetime.fromisoformat(iso_str).astimezone(timezone.utc)

def _json(status, body):
    return { "statusCode": status, "headers": {"Content-Type":"application/json"},
             "body": json.dumps(body) }

def lambda_handler(event, context):
    try:
        # Initialize resources inside the handler
        dynamodb = boto3.resource("dynamodb")
        STATE_TABLE = dynamodb.Table(os.environ["STATE_TABLE"])
        SESSIONS_TABLE = dynamodb.Table(os.environ["SESSIONS_TABLE"])
        USER_ID = os.environ.get("USER_ID", "rob")
        THRESHOLD_MIN = int(os.environ.get("THRESHOLD_MIN", "300"))
        RESET_AFTER = os.environ.get("RESET_AFTER_NOTIFY", "true").lower() == "true"

        # --- Auth ---
        try:
            auth = event["headers"].get("authorization") or event["headers"].get("Authorization")
        except Exception:
            return _json(401, {"error":"unauthorized"})
        if not auth or not auth.startswith("Bearer "):
            return _json(401, {"error":"unauthorized"})
        if auth.split(" ",1)[1] != _get_token():
            return _json(401, {"error":"unauthorized"})

        # --- Parse payload ---
        try:
            body = json.loads(event.get("body","") or "{}")
            ev   = body["event"]               # "arrive" or "leave"
            # Use server time instead of client timestamp for reliability
            ts   = datetime.now(timezone.utc)
        except Exception as e:
            return _json(400, {"error":"bad_request", "detail": str(e)})

        if ev not in ("arrive", "leave", "set_minutes"):
            return _json(400, {"error":"bad_request", "detail":"event must be arrive|leave|set_minutes"})

        # Debug: manually set accumulated minutes
        if ev == "set_minutes":
            minutes_to_set = int(body.get("minutes", 0))
            STATE_TABLE.put_item(Item={"user": USER_ID, "accum_minutes": minutes_to_set})
            return _json(200, {"ok": True, "debug": "minutes_set", "total_minutes": minutes_to_set})

        if ev == "arrive":
            # If an open session exists, do nothing; else start one
            open_exists = SESSIONS_TABLE.scan(
                FilterExpression="#u = :u AND attribute_not_exists(ended_at)",
                ExpressionAttributeNames={"#u": "user"},
                ExpressionAttributeValues={":u": USER_ID},
                ProjectionExpression="id",
                Limit=1
            ).get("Items", [])
            if not open_exists:
                SESSIONS_TABLE.put_item(Item={
                    "user": USER_ID,
                    "id": str(uuid.uuid4()),
                    "started_at": ts.isoformat().replace("+00:00","Z")
                })
            return _json(200, {"ok": True, "should_notify": False})

        # ev == "leave" -> close most recent open session
        items = SESSIONS_TABLE.scan(
            FilterExpression="#u = :u AND attribute_not_exists(ended_at)",
            ExpressionAttributeNames={"#u": "user"},
            ExpressionAttributeValues={":u": USER_ID},
        ).get("Items", [])

        if not items:
            return _json(200, {"ok": True, "should_notify": False})

        # pick the latest by started_at
        sess = max(items, key=lambda it: it["started_at"])
        started = _iso_to_dt(sess["started_at"])
        minutes = max(0, int((ts - started).total_seconds() // 60))

        # close session
        SESSIONS_TABLE.update_item(
            Key={"user": USER_ID, "id": sess["id"]},
            UpdateExpression="SET ended_at=:e",
            ExpressionAttributeValues={":e": ts.isoformat().replace("+00:00","Z")}
        )

        # update accumulator
        state = STATE_TABLE.get_item(Key={"user": USER_ID}).get("Item") or {"user": USER_ID, "accum_minutes": 0}
        total = int(state.get("accum_minutes", 0)) + minutes
        should_notify = total >= THRESHOLD_MIN

        if should_notify and RESET_AFTER:
            STATE_TABLE.put_item(Item={
                "user": USER_ID,
                "accum_minutes": 0,
                "last_notified_at": datetime.now(timezone.utc).isoformat().replace("+00:00","Z")
            })
        else:
            STATE_TABLE.put_item(Item={"user": USER_ID, "accum_minutes": total})

        return _json(200, {"ok": True, "minutes_added": minutes, "total_minutes": total, "should_notify": should_notify})
        
    except Exception as e:
        import traceback
        return _json(500, {"error": "internal_error", "detail": str(e), "traceback": traceback.format_exc()})
