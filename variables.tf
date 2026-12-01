variable "active_target_group" {
  description = "Active target group for Blue-Green ALB traffic shifting (blue or green)"
  type        = string
  default     = "blue"

  validation {
    condition     = contains(["blue", "green"], var.active_target_group)
    error_message = "active_target_group must be either \"blue\" or \"green\"."
  }
}
