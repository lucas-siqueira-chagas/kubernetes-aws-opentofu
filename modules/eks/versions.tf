# EN-US: Sets the minimum OpenTofu version and AWS provider compatibility range.
# PT-BR: Define a versão mínima do OpenTofu e o intervalo compatível do provider AWS.
terraform {
  required_version = ">= 1.6.0"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = ">= 5.40, < 7.0"
    }
  }
}
