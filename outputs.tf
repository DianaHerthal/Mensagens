output "ip_address" {
  value = {
    for k, v in libvirt_domain.domain-ubuntu : k => try(v.network_interface[0].addresses[0], null)
  }
}