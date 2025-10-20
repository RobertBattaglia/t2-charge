output "http_api_endpoint" {
  value = aws_apigatewayv2_api.http_api.api_endpoint
}

output "state_table" {
  value = aws_dynamodb_table.state.name
}

output "sessions_table" {
  value = aws_dynamodb_table.sessions.name
}
