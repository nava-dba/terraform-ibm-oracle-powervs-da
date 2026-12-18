########################################################
# VPC Landing Zone Outputs
########################################################

output "prefix" {
  description = "The prefix used for all resources."
  value       = var.prefix
}

output "powervs_zone" {
  description = "PowerVS zone where infrastructure is deployed."
  value       = var.powervs_zone
}

output "powervs_resource_group_name" {
  description = "IBM Cloud resource group name."
  value       = var.powervs_resource_group_name
}

########################################################
# Access and Network Services
########################################################

output "access_host_or_ip" {
  description = "Management (bastion) host IP address for SSH access."
  value       = module.standard.access_host_or_ip
}

output "ansible_host_or_ip" {
  description = "Network services VSI IP address (Ansible execution node)."
  value       = module.standard.ansible_host_or_ip
}

output "proxy_host_or_ip_port" {
  description = "SQUID proxy server address and port."
  value       = module.standard.proxy_host_or_ip_port
}

output "dns_host_or_ip" {
  description = "DNS forwarder IP address."
  value       = module.standard.dns_host_or_ip
}

output "ntp_host_or_ip" {
  description = "NTP server IP address."
  value       = module.standard.ntp_host_or_ip
}

output "nfs_host_or_ip_path" {
  description = "NFS server path for shared storage."
  value       = module.standard.nfs_host_or_ip_path
}

output "network_services_config" {
  description = "Complete network services configuration."
  value       = module.standard.network_services_config
}

########################################################
# PowerVS Workspace
########################################################

output "powervs_workspace_name" {
  description = "Name of the PowerVS workspace."
  value       = module.standard.powervs_workspace_name
}

output "powervs_workspace_id" {
  description = "ID of the PowerVS workspace."
  value       = module.standard.powervs_workspace_id
}

output "powervs_workspace_guid" {
  description = "GUID of the PowerVS workspace."
  value       = module.standard.powervs_workspace_guid
}

output "powervs_ssh_public_key" {
  description = "SSH public key details in PowerVS workspace."
  value       = module.standard.powervs_ssh_public_key
}

output "powervs_management_subnet" {
  description = "PowerVS management subnet details."
  value       = module.standard.powervs_management_subnet
}

########################################################
# Transit Gateway
########################################################

output "transit_gateway_name" {
  description = "Name of the transit gateway."
  value       = module.standard.transit_gateway_name
}

output "transit_gateway_id" {
  description = "ID of the transit gateway."
  value       = module.standard.transit_gateway_id
}

########################################################
# VPC Infrastructure
########################################################

output "vpc_names" {
  description = "List of VPC names."
  value       = module.standard.vpc_names
}

output "vsi_list" {
  description = "List of VSI details (name, id, zone, IP, VPC, floating IP)."
  value       = module.standard.vsi_list
}

output "vsi_names" {
  description = "List of VSI names."
  value       = module.standard.vsi_names
}

########################################################
# Oracle RAC Cluster
########################################################

output "rac_node_count" {
  description = "Number of nodes in the RAC cluster."
  value       = var.rac_nodes
}

output "rac_cluster_nodes" {
  description = "List of RAC cluster node details."
  value = [
    for idx in range(var.rac_nodes) : {
      name          = local.rac_instances[idx].server_name
      id            = local.rac_instances[idx].pvm_instance_id
      management_ip = local.get_ip_by_network[idx][local.mgmt_network_name]
      public_ip     = local.get_ip_by_network[idx][local.pub_network_name]
      private1_ip   = local.get_ip_by_network[idx][local.priv1_network_name]
      private2_ip   = local.get_ip_by_network[idx][local.priv2_network_name]
    }
  ]
}

output "rac_scan_name" {
  description = "Oracle RAC SCAN name."
  value       = local.scan_name
}

output "rac_scan_ips" {
  description = "Oracle RAC SCAN IP addresses."
  value       = local.scan_ips_list
}

########################################################
# Oracle Database Configuration
########################################################

output "oracle_sid" {
  description = "Oracle System Identifier (SID)."
  value       = var.ora_sid
}

output "oracle_database_name" {
  description = "Oracle RAC database name (typically SID for RAC)."
  value       = var.ora_sid
}

########################################################
# Network Configuration
########################################################

output "rac_networks" {
  description = "RAC network configuration."
  value = {
    management = module.standard.powervs_management_subnet
    public     = { name = ibm_pi_network.rac_public.pi_network_name, id = ibm_pi_network.rac_public.network_id, cidr = ibm_pi_network.rac_public.pi_cidr }
    private1   = { name = ibm_pi_network.rac_private1.pi_network_name, id = ibm_pi_network.rac_private1.network_id, cidr = ibm_pi_network.rac_private1.pi_cidr }
    private2   = { name = ibm_pi_network.rac_private2.pi_network_name, id = ibm_pi_network.rac_private2.network_id, cidr = ibm_pi_network.rac_private2.pi_cidr }
  }
}

########################################################
# Optional: Monitoring
########################################################

output "monitoring_instance" {
  description = "IBM Cloud Monitoring instance details."
  value       = module.standard.monitoring_instance
}

########################################################
# Optional: Security and Compliance
########################################################

output "scc_wp_instance" {
  description = "Security and Compliance Center Workload Protection instance details."
  value       = module.standard.scc_wp_instance
}

########################################################
# SSH Access Instructions
########################################################

output "ssh_access_instructions" {
  description = "Instructions for SSH access to the Oracle RAC cluster."
  value       = <<-EOT

    ========================================
    SSH Access Instructions - Oracle RAC
    ========================================

    1. Access Management (Bastion) Host:
       ssh root@${module.standard.access_host_or_ip}

    2. From the bastion, access RAC nodes through the network services VSI (Ansible host):
       ${join("\n       ", [for idx in range(var.rac_nodes) : "ssh root@${local.get_ip_by_network[idx][local.mgmt_network_name]}  # ${local.rac_instances[idx].server_name}"])}

    3. Oracle RAC Database Connection:
       - Database Name: ${var.ora_sid}
       - SCAN Name: ${local.scan_name}.${var.cluster_domain}
       - SCAN IPs: ${join(", ", local.scan_ips_list)}
       - Connect String: ${var.ora_sid}/<password>@${local.scan_name}.${var.cluster_domain}:1521/${var.ora_sid}
       - Connect as SYSDBA: sqlplus / as sysdba

    4. Network Services:
       - Proxy: ${module.standard.proxy_host_or_ip_port}
       - DNS: ${module.standard.dns_host_or_ip}
       - NTP: ${module.standard.ntp_host_or_ip}
       - NFS: ${module.standard.nfs_host_or_ip_path}

    5. RAC Cluster Management:
       - Check cluster status: crsctl stat res -t
       - Check ASM status: asmcmd lsdg
       - Check database status: srvctl status database -d ${var.ora_sid}

    ========================================
  EOT
}

########################################################
# RAC Cluster Summary
########################################################

output "rac_cluster_summary" {
  description = "Summary of the Oracle RAC cluster configuration."
  value = {
    cluster_name  = var.cluster_name
    node_count    = var.rac_nodes
    scan_name     = "${local.scan_name}.${var.cluster_domain}"
    scan_ips      = local.scan_ips_list
    database_name = var.ora_sid
    nodes = [
      for idx in range(var.rac_nodes) : {
        hostname      = local.rac_instances[idx].server_name
        management_ip = local.get_ip_by_network[idx][local.mgmt_network_name]
        public_ip     = local.get_ip_by_network[idx][local.pub_network_name]
      }
    ]
  }
}
########################################################
# RAC Network Outputs
########################################################

output "rac_networks_created" {
  description = "Automatically created RAC networks"
  value = {
    public = {
      name = ibm_pi_network.rac_public.pi_network_name
      id   = ibm_pi_network.rac_public.network_id
      cidr = ibm_pi_network.rac_public.pi_cidr
    }
    private1 = {
      name = ibm_pi_network.rac_private1.pi_network_name
      id   = ibm_pi_network.rac_private1.network_id
      cidr = ibm_pi_network.rac_private1.pi_cidr
    }
    private2 = {
      name = ibm_pi_network.rac_private2.pi_network_name
      id   = ibm_pi_network.rac_private2.network_id
      cidr = ibm_pi_network.rac_private2.pi_cidr
    }
  }
}
