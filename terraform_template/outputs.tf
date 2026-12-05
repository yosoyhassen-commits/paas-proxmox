output "ip_address" {
  value = var.ip_address
}
output "url" {
  value = "http://${var.ip_address}"
}
output "framework" {
  value = var.framework
}
