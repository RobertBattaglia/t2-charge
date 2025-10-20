terraform {
  required_version = ">= 1.6.0"
  required_providers {
    aws = { source = "hashicorp/aws", version = ">= 5.0" }
    archive = { source = "hashicorp/archive", version = ">= 2.4.0" }
  }
}

provider "aws" {
  region  = var.region
  profile = "r083rt164@gmail.com"
}

locals {
  name_prefix = "${var.project}-${var.env}"
}

# --- SSM Parameter: Bearer token ---
resource "aws_ssm_parameter" "auth_token" {
  name      = "/gym/auth_token"
  type      = "SecureString"
  value     = var.auth_token
  overwrite = true
}

# --- DynamoDB tables ---
resource "aws_dynamodb_table" "state" {
  name         = "${local.name_prefix}-state"
  billing_mode = "PAY_PER_REQUEST"
  hash_key     = "user"

  attribute {
    name = "user"
    type = "S"
  }
}

resource "aws_dynamodb_table" "sessions" {
  name         = "${local.name_prefix}-sessions"
  billing_mode = "PAY_PER_REQUEST"
  hash_key     = "user"
  range_key    = "id"

  attribute {
    name = "user"
    type = "S"
  }
  attribute {
    name = "id"
    type = "S"
  }
}

# --- IAM role + policy for Lambda ---
resource "aws_iam_role" "lambda_role" {
  name               = "${local.name_prefix}-lambda-role"
  assume_role_policy = data.aws_iam_policy_document.lambda_assume.json
}

data "aws_iam_policy_document" "lambda_assume" {
  statement {
    actions = ["sts:AssumeRole"]
    principals {
      type        = "Service"
      identifiers = ["lambda.amazonaws.com"]
    }
  }
}

data "aws_iam_policy_document" "lambda_policy" {
  statement {
    sid     = "CloudWatchLogs"
    actions = ["logs:CreateLogGroup","logs:CreateLogStream","logs:PutLogEvents"]
    resources = ["*"]
  }
  statement {
    sid = "DynamoAccess"
    actions = ["dynamodb:PutItem","dynamodb:GetItem","dynamodb:UpdateItem","dynamodb:Query","dynamodb:Scan"]
    resources = [
      aws_dynamodb_table.state.arn,
      aws_dynamodb_table.sessions.arn
    ]
  }
  statement {
    sid = "ReadSSMParam"
    actions = ["ssm:GetParameter","ssm:GetParameters","ssm:GetParameterHistory"]
    resources = [aws_ssm_parameter.auth_token.arn]
  }
}

resource "aws_iam_policy" "lambda_inline" {
  name   = "${local.name_prefix}-lambda-policy"
  policy = data.aws_iam_policy_document.lambda_policy.json
}

resource "aws_iam_role_policy_attachment" "lambda_attach" {
  role       = aws_iam_role.lambda_role.name
  policy_arn = aws_iam_policy.lambda_inline.arn
}

# --- Package Lambda code ---
data "archive_file" "lambda_zip" {
  type        = "zip"
  source_dir  = "${path.module}/../lambda"
  output_path = "${path.module}/lambda.zip"
}

# --- Lambda function ---
resource "aws_lambda_function" "handler" {
  function_name = "${local.name_prefix}-handler"
  role          = aws_iam_role.lambda_role.arn
  handler       = "app.lambda_handler"
  runtime       = "python3.12"
  filename      = data.archive_file.lambda_zip.output_path
  memory_size   = 128
  timeout       = 5

  environment {
    variables = {
      STATE_TABLE      = aws_dynamodb_table.state.name
      SESSIONS_TABLE   = aws_dynamodb_table.sessions.name
      AUTH_PARAM_NAME  = aws_ssm_parameter.auth_token.name
      USER_ID          = "rob"
      THRESHOLD_MIN    = "300"
      RESET_AFTER_NOTIFY = "true"   # set "false" to keep accumulating
    }
  }
}

# --- API Gateway (HTTP API) ---
resource "aws_apigatewayv2_api" "http_api" {
  name          = "${local.name_prefix}-api"
  protocol_type = "HTTP"
}

resource "aws_apigatewayv2_integration" "lambda_integration" {
  api_id                 = aws_apigatewayv2_api.http_api.id
  integration_type       = "AWS_PROXY"
  integration_uri        = aws_lambda_function.handler.invoke_arn
  payload_format_version = "2.0"
}

resource "aws_apigatewayv2_route" "post_gym_event" {
  api_id    = aws_apigatewayv2_api.http_api.id
  route_key = "POST /gym_event"
  target    = "integrations/${aws_apigatewayv2_integration.lambda_integration.id}"
}

resource "aws_lambda_permission" "allow_apigw" {
  statement_id  = "AllowAPIGatewayInvoke"
  action        = "lambda:InvokeFunction"
  function_name = aws_lambda_function.handler.function_name
  principal     = "apigateway.amazonaws.com"
  source_arn    = "${aws_apigatewayv2_api.http_api.execution_arn}/*/*"
}

resource "aws_apigatewayv2_stage" "default" {
  api_id      = aws_apigatewayv2_api.http_api.id
  name        = "$default"
  auto_deploy = true
}

# --- Monitoring: Alarm on 5XX + Lambda errors ---
resource "aws_cloudwatch_log_group" "lambda_lg" {
  name              = "/aws/lambda/${aws_lambda_function.handler.function_name}"
  retention_in_days = 14
}

resource "aws_sns_topic" "alarms" {
  name = "${local.name_prefix}-alarms"
}

resource "aws_sns_topic_subscription" "alarm_email" {
  topic_arn = aws_sns_topic.alarms.arn
  protocol  = "email"
  endpoint  = var.alarm_email
}

# Simple alarm: Lambda errors > 0 in 5 minutes
resource "aws_cloudwatch_metric_alarm" "lambda_errors" {
  alarm_name          = "${local.name_prefix}-lambda-errors"
  comparison_operator = "GreaterThanThreshold"
  evaluation_periods  = 1
  metric_name         = "Errors"
  namespace           = "AWS/Lambda"
  period              = 300
  statistic           = "Sum"
  threshold           = 0
  alarm_actions       = [aws_sns_topic.alarms.arn]
  dimensions = {
    FunctionName = aws_lambda_function.handler.function_name
  }
}

output "api_base_url" {
  value = aws_apigatewayv2_api.http_api.api_endpoint
}
