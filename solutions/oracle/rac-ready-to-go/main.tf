########################################################
# Oracle Real Application Clusters (RAC) - Ready to Go
#
# Union of the si-ready-to-go and rac solutions.
#
# From si-ready-to-go:
# 1. VPC Landing Zone (Management + Network Services VSIs, Transit Gateway,
#    PowerVS workspace, SQUID, DNS, NTP and File Storage NFS)
# 2. Ansible host (network services VSI) used to run all playbooks
# 3. Oracle binaries downloaded from COS to the File Storage share
#
# From rac:
# 4. N AIX RAC nodes with node-local (rootvg, oravg, arch) and
#    shared (CRSDG, DATA, REDO, GIMR) volumes
# 5. DNS records for the nodes, node VIPs and SCAN
# 6. Oracle Grid Infrastructure and RAC database installation
########################################################

########################################################
# VPC Landing Zone Module
# Creates complete infrastructure:
# - VPC with Management and Network Services VSIs
# - Transit Gateway connecting VPC to PowerVS
# - PowerVS Workspace with management network
# - Network services: SQUID proxy, DNS, NTP, NFS, Ansible
########################################################

module "standard" {
  source  = "terraform-ibm-modules/powervs-infrastructure/ibm//modules/powervs-vpc-landing-zone"
  version = "11.5.0"

  providers = {
    ibm.ibm-is = ibm.ibm-is
    ibm.ibm-pi = ibm.ibm-pi
    ibm.ibm-sm = ibm.ibm-sm
  }

  powervs_zone                = var.powervs_zone
  powervs_resource_group_name = var.powervs_resource_group_name
  prefix                      = var.prefix
  external_access_ip          = var.external_access_ip
  vpc_intel_images            = var.vpc_intel_images
  ssh_public_key              = var.ssh_public_key
  ssh_private_key             = var.ssh_private_key
  powervs_management_network  = { name = "${var.prefix}-oracle-mgmt", cidr = var.powervs_management_network_cidr }
  powervs_backup_network      = null
  configure_dns_forwarder     = true
  configure_ntp_forwarder     = true
  configure_nfs_server        = true
  nfs_server_config           = var.nfs_server_config
  dns_forwarder_config        = { "dns_servers" : "161.26.0.7; 161.26.0.8; 9.9.9.9;" }
  tags                        = var.pi_user_tags
  client_to_site_vpn          = var.client_to_site_vpn
  sm_service_plan             = var.sm_service_plan
  existing_sm_instance_guid   = var.existing_sm_instance_guid
  existing_sm_instance_region = var.existing_sm_instance_region
  vpc_subnet_cidrs            = var.vpc_subnet_cidrs
}

########################################################
# Get File Storage NFS info from Landing Zone module
# Dynamically extracts NFS server and device path
########################################################

locals {
  # Format: "10.41.10.5:/7252ceba_8a49_4048_881b_94d0b63ea2d9"
  nfs_host_or_ip_path_parts = split(":", module.standard.nfs_host_or_ip_path)
  nfs_server                = local.nfs_host_or_ip_path_parts[0]
  nfs_device                = local.nfs_host_or_ip_path_parts[1]

  squid_server_ip = split(":", module.standard.proxy_host_or_ip_port)[0]
}

########################################################
# Reconfigure Ansible Host with Ready-to-Go Script
# Installs the ansible collections through the SQUID proxy
########################################################

resource "terraform_data" "reconfigure_ansible_host" {
  depends_on = [module.standard]

  connection {
    type         = "ssh"
    user         = "root"
    bastion_host = module.standard.access_host_or_ip
    host         = module.standard.ansible_host_or_ip
    private_key  = var.ssh_private_key
    agent        = false
    timeout      = "5m"
  }

  # Copy the ready-to-go ansible configuration script
  provisioner "file" {
    source      = "${path.module}/../../../modules/ansible/ansible_node_packages_ready_to_go.sh"
    destination = "/tmp/ansible_node_packages_ready_to_go.sh"
  }

  # Execute the script to install collections properly
  provisioner "remote-exec" {
    inline = [
      "chmod +x /tmp/ansible_node_packages_ready_to_go.sh",
      "squid_server_ip=${local.squid_server_ip} hosts_file_entries='' /tmp/ansible_node_packages_ready_to_go.sh",
      "rm -f /tmp/ansible_node_packages_ready_to_go.sh"
    ]
  }
}

########################################################
# PowerVS RAC Networks
# Public (client, VIP and SCAN), private1 and private2 (interconnect)
# Note: ARP broadcast must be enabled on the PowerVS workspace
#       (IBM Support ticket) for VIP and SCAN failover.
########################################################

# Fails the plan when any of the networks of this deployment overlap each other
resource "terraform_data" "validate_network_cidrs" {
  lifecycle {
    precondition {
      condition     = length(local.overlapping_cidrs) == 0
      error_message = "Overlapping network CIDRs detected: ${join("; ", local.overlapping_cidrs)}. Each network of the deployment (PowerVS management, RAC public, RAC private 1 and 2, VPC subnets and VPN client pool) needs its own non-overlapping CIDR."
    }
  }
}

# Public network. IPs .241 - .254 are reserved for SCAN (.241-.243) and node VIPs (.245+),
# therefore only .2 - .240 are handed out to the instances.
resource "ibm_pi_network" "rac_public" {
  provider   = ibm.ibm-pi
  depends_on = [terraform_data.validate_network_cidrs]

  pi_cloud_instance_id = local.workspace_guid
  pi_network_name      = "${var.prefix}-rac-pub"
  pi_network_type      = "vlan"
  pi_cidr              = var.rac_public_cidr
  pi_gateway           = cidrhost(var.rac_public_cidr, 1)
  pi_dns               = [module.standard.dns_host_or_ip]
  pi_network_mtu       = 1450
  pi_arp_broadcast     = "enable"

  pi_ipaddress_range {
    pi_starting_ip_address = cidrhost(var.rac_public_cidr, 2)
    pi_ending_ip_address   = cidrhost(var.rac_public_cidr, 240)
  }

  timeouts {
    create = "10m"
  }
}

# Private network 1 (interconnect with jumbo frames)
resource "ibm_pi_network" "rac_private1" {
  provider   = ibm.ibm-pi
  depends_on = [terraform_data.validate_network_cidrs]

  pi_cloud_instance_id = local.workspace_guid
  pi_network_name      = "${var.prefix}-rac-priv1"
  pi_network_type      = "vlan"
  pi_cidr              = var.rac_private1_cidr
  pi_gateway           = cidrhost(var.rac_private1_cidr, 1)
  pi_dns               = [module.standard.dns_host_or_ip]
  pi_network_mtu       = 9000
  pi_arp_broadcast     = "enable"

  timeouts {
    create = "10m"
  }
}

# Private network 2 (interconnect with jumbo frames)
resource "ibm_pi_network" "rac_private2" {
  provider   = ibm.ibm-pi
  depends_on = [terraform_data.validate_network_cidrs]

  pi_cloud_instance_id = local.workspace_guid
  pi_network_name      = "${var.prefix}-rac-priv2"
  pi_network_type      = "vlan"
  pi_cidr              = var.rac_private2_cidr
  pi_gateway           = cidrhost(var.rac_private2_cidr, 1)
  pi_dns               = [module.standard.dns_host_or_ip]
  pi_network_mtu       = 9000
  pi_arp_broadcast     = "enable"

  timeouts {
    create = "10m"
  }
}

locals {
  # Ordered network list: [0]=management, [1]=public, [2]=private1, [3]=private2
  # The interface order on AIX is therefore en0, en1, en2, en3
  rac_networks = [
    { name = module.standard.powervs_management_subnet.name, id = module.standard.powervs_management_subnet.id },
    { name = ibm_pi_network.rac_public.pi_network_name, id = ibm_pi_network.rac_public.network_id },
    { name = ibm_pi_network.rac_private1.pi_network_name, id = ibm_pi_network.rac_private1.network_id },
    { name = ibm_pi_network.rac_private2.pi_network_name, id = ibm_pi_network.rac_private2.network_id },
  ]

  mgmt_network_name  = local.rac_networks[0].name
  pub_network_name   = local.rac_networks[1].name
  priv1_network_name = local.rac_networks[2].name
  priv2_network_name = local.rac_networks[3].name

  netmask_pub   = cidrnetmask(var.rac_public_cidr)
  netmask_priv1 = cidrnetmask(var.rac_private1_cidr)

  # Auto-generate SCAN IPs from the public network
  scan_ips_list = [
    cidrhost(var.rac_public_cidr, 241),
    cidrhost(var.rac_public_cidr, 242),
    cidrhost(var.rac_public_cidr, 243)
  ]
}

########################################################
# PowerVS AIX Instances for Oracle RAC
########################################################

resource "ibm_pi_instance" "rac_nodes" {
  provider = ibm.ibm-pi
  # Instances are attached to the networks only at creation time; pi_network is ignored afterwards
  depends_on = [module.standard]

  pi_cloud_instance_id = local.workspace_guid
  pi_instance_name     = "${var.prefix}-aix"
  pi_image_id          = var.pi_aix_image_name
  pi_key_pair_name     = module.standard.powervs_ssh_public_key.name
  pi_memory            = var.pi_aix_instance.memory_gb
  pi_processors        = local.pi_aix_cpu_cores
  pi_proc_type         = var.pi_aix_instance.core_type
  pi_sys_type          = var.pi_aix_instance.machine_type

  dynamic "pi_network" {
    for_each = local.rac_networks
    content {
      network_id = pi_network.value.id
    }
  }

  pi_storage_type          = "tier1"
  pi_pin_policy            = var.pi_aix_instance.pin_policy
  pi_health_status         = var.pi_aix_instance.health_status
  pi_storage_pool_affinity = false
  pi_replicants            = var.rac_nodes
  pi_replication_scheme    = "suffix"
  pi_replication_policy    = var.pi_replication_policy
  pi_user_tags             = var.pi_user_tags

  timeouts {
    create = "50m"
  }

  lifecycle {
    ignore_changes = [
      pi_cloud_instance_id,
      pi_image_id,
      pi_instance_name,
      pi_user_tags,
      pi_network
    ]
  }
}

# Delay after creation of the VMs
resource "time_sleep" "wait_after_rac_vm_creation" {
  depends_on      = [ibm_pi_instance.rac_nodes]
  create_duration = "180s"
}

# Refresh the data to get all IPs
data "ibm_pi_instances" "workspace_instances" {
  provider = ibm.ibm-pi

  depends_on           = [time_sleep.wait_after_rac_vm_creation]
  pi_cloud_instance_id = local.workspace_guid
}

locals {
  # Filter and map instances by server_name for easy lookup
  rac_instance_map = {
    for instance in data.ibm_pi_instances.workspace_instances.pvm_instances :
    instance.server_name => instance
    if can(regex("^${var.prefix}-aix-[0-9]+$", instance.server_name))
  }

  # Ordered list of the RAC instances
  rac_instances = [
    for idx in range(var.rac_nodes) :
    local.rac_instance_map["${var.prefix}-aix-${idx + 1}"]
  ]

  get_ip_by_network = {
    for idx in range(var.rac_nodes) :
    idx => {
      for net_name in [local.mgmt_network_name, local.pub_network_name, local.priv1_network_name, local.priv2_network_name] :
      net_name => try([
        for n in local.rac_instances[idx].networks :
        n.ip if n.network_name == net_name
      ][0], null)
    }
  }

  hosts_and_vars = {
    for idx in range(var.rac_nodes) :
    local.rac_instances[idx].server_name => {
      ip                     = local.get_ip_by_network[idx][local.mgmt_network_name]
      EXTEND_ROOT_VOLUME_WWN = ibm_pi_volume.node_rootvg[idx].wwn
    }
  }

  # Management IPs of the AIX nodes used by Ansible
  aix_primary_ips = [
    for idx in range(var.rac_nodes) :
    local.get_ip_by_network[idx][local.mgmt_network_name]
  ]

  aix_instance_ids = [
    for idx in range(var.rac_nodes) : local.rac_instances[idx].pvm_instance_id
  ]
}

########################################################
# Create Local and Shared Volumes
########################################################

# --- Node-local volumes: rootvg ---
resource "ibm_pi_volume" "node_rootvg" {
  provider   = ibm.ibm-pi
  depends_on = [data.ibm_pi_instances.workspace_instances]
  count      = var.rac_nodes

  pi_cloud_instance_id = local.workspace_guid
  pi_volume_name       = "${var.prefix}-aix-${count.index + 1}-${local.pi_boot_volume.name}"
  pi_volume_size       = local.pi_boot_volume.size
  pi_volume_type       = local.pi_boot_volume.tier
  pi_volume_shareable  = false
  pi_user_tags         = var.pi_user_tags

  lifecycle {
    ignore_changes = [pi_user_tags]
  }
}

# --- Node-local volumes: oravg (multiple per node) ---
resource "ibm_pi_volume" "node_oravg" {
  provider   = ibm.ibm-pi
  depends_on = [data.ibm_pi_instances.workspace_instances]
  count      = local.total_oravg_volumes

  pi_cloud_instance_id = local.workspace_guid
  pi_volume_name       = "${var.prefix}-aix-${local.expanded_oravg_volumes[count.index].node_index + 1}-${local.expanded_oravg_volumes[count.index].name}"
  pi_volume_size       = local.expanded_oravg_volumes[count.index].size
  pi_volume_type       = local.expanded_oravg_volumes[count.index].tier
  pi_volume_shareable  = false
  pi_user_tags         = var.pi_user_tags

  lifecycle {
    ignore_changes = [pi_user_tags]
  }
}

# --- Node-local volumes: arch ---
resource "ibm_pi_volume" "node_arch" {
  provider   = ibm.ibm-pi
  depends_on = [data.ibm_pi_instances.workspace_instances]
  count      = local.total_arch_volumes

  pi_cloud_instance_id = local.workspace_guid
  pi_volume_name       = "${var.prefix}-aix-${local.expanded_arch_volumes[count.index].node_index + 1}-${local.expanded_arch_volumes[count.index].name}"
  pi_volume_size       = local.expanded_arch_volumes[count.index].size
  pi_volume_type       = local.expanded_arch_volumes[count.index].tier
  pi_volume_shareable  = false
  pi_user_tags         = var.pi_user_tags

  lifecycle {
    ignore_changes = [pi_user_tags]
  }
}

# --- Shared volumes: CRSDG, DATA, REDO, GIMR ---
resource "ibm_pi_volume" "shared" {
  provider   = ibm.ibm-pi
  depends_on = [data.ibm_pi_instances.workspace_instances]
  count      = local.shared_count

  pi_cloud_instance_id = local.workspace_guid
  pi_volume_name       = "${var.prefix}-asm-${local.expanded_shared_volumes[count.index].name}"
  pi_volume_size       = local.expanded_shared_volumes[count.index].size
  pi_volume_type       = local.expanded_shared_volumes[count.index].tier
  pi_volume_shareable  = true
  pi_user_tags         = var.pi_user_tags

  lifecycle {
    ignore_changes = [pi_user_tags]
  }
}

# Attach volumes serially to avoid resource busy errors
# --- Attach node-local volumes: rootvg ---
resource "ibm_pi_volume_attach" "node_rootvg_attach" {
  provider = ibm.ibm-pi
  count    = var.rac_nodes

  pi_cloud_instance_id = local.workspace_guid
  pi_instance_id       = local.aix_instance_ids[count.index]
  pi_volume_id         = ibm_pi_volume.node_rootvg[count.index].volume_id

  lifecycle {
    ignore_changes = [pi_instance_id]
  }
}

# --- Attach node-local volumes: oravg ---
resource "ibm_pi_volume_attach" "node_oravg_attach" {
  provider = ibm.ibm-pi
  count    = local.total_oravg_volumes

  pi_cloud_instance_id = local.workspace_guid
  pi_instance_id       = local.aix_instance_ids[local.expanded_oravg_volumes[count.index].node_index]
  pi_volume_id         = ibm_pi_volume.node_oravg[count.index].volume_id

  depends_on = [ibm_pi_volume_attach.node_rootvg_attach]

  lifecycle {
    ignore_changes = [pi_instance_id]
  }
}

# --- Attach node-local volumes: arch ---
resource "ibm_pi_volume_attach" "node_arch_attach" {
  provider = ibm.ibm-pi
  count    = local.total_arch_volumes

  pi_cloud_instance_id = local.workspace_guid
  pi_instance_id       = local.aix_instance_ids[local.expanded_arch_volumes[count.index].node_index]
  pi_volume_id         = ibm_pi_volume.node_arch[count.index].volume_id

  depends_on = [ibm_pi_volume_attach.node_oravg_attach]

  lifecycle {
    ignore_changes = [pi_instance_id]
  }
}

# --- Attach shared volumes to the first node (avoids multiattach "Conflict" error) ---
resource "ibm_pi_volume_attach" "shared_attach_node0" {
  provider = ibm.ibm-pi
  count    = local.shared_count

  pi_cloud_instance_id = local.workspace_guid
  pi_instance_id       = local.aix_instance_ids[0]
  pi_volume_id         = ibm_pi_volume.shared[count.index].volume_id

  depends_on = [ibm_pi_volume_attach.node_arch_attach]

  lifecycle {
    ignore_changes = [pi_instance_id]
  }
}

# --- Attach shared volumes to the remaining nodes ---
resource "ibm_pi_volume_attach" "shared_attach_other_nodes" {
  provider = ibm.ibm-pi
  count    = (var.rac_nodes - 1) * local.shared_count

  pi_cloud_instance_id = local.workspace_guid

  # node index: 1..N-1
  pi_instance_id = local.aix_instance_ids[
    1 + floor(count.index / local.shared_count)
  ]

  # volume index: 0..shared_count-1
  pi_volume_id = ibm_pi_volume.shared[
    count.index % local.shared_count
  ].volume_id

  depends_on = [ibm_pi_volume_attach.shared_attach_node0]

  lifecycle {
    ignore_changes = [pi_instance_id]
  }
}

########################################################
# AIX Instances Initialization
# - Configure proxy settings
# - Extend root volumes
# - Configure root password, ssh and RAC prerequisites
########################################################

locals {
  playbook_aix_init_vars = {
    PROXY_IP_PORT          = module.standard.proxy_host_or_ip_port
    NO_PROXY               = local.powervs_network_services_config.squid.no_proxy_hosts
    ORA_NFS_HOST           = local.nfs_server
    ORA_NFS_DEVICE         = local.nfs_device
    EXTEND_ROOT_VOLUME_WWN = "" # Empty for RAC - taken per node from the inventory (hosts_and_vars)
    AIX_INIT_MODE          = "rac"
    ROOT_PASSWORD          = var.root_password
  }
}

module "pi_instance_aix_init" {
  source     = "../../../modules/ansible"
  depends_on = [ibm_pi_volume_attach.shared_attach_other_nodes, terraform_data.reconfigure_ansible_host]

  deployment_type        = "public"
  bastion_host_ip        = module.standard.access_host_or_ip
  squid_server_ip        = local.squid_server_ip
  ansible_host_or_ip     = module.standard.ansible_host_or_ip
  ssh_private_key        = var.ssh_private_key
  configure_ansible_host = false

  src_script_template_name = "aix-init/ansible_exec.sh.tftpl"
  dst_script_file_name     = "aix_init.sh"

  src_playbook_template_name = "aix-init/playbook-aix-init.yml.tftpl"
  dst_playbook_file_name     = "aix-init-playbook.yml"
  playbook_template_vars     = local.playbook_aix_init_vars

  src_inventory_template_name = "inventory-rac.tftpl"
  dst_inventory_file_name     = "aix-init-inventory"
  inventory_template_vars = {
    host_or_ip     = local.aix_primary_ips
    hosts_and_vars = local.hosts_and_vars
  }
}

########################################################
# Mount the File Storage NFS share on every AIX node
# The RAC collection skips its own showmount based NFS
# configuration when /nfs is already defined on the node
########################################################

module "pi_instance_aix_nfs_mount" {
  source     = "../../../modules/ansible"
  depends_on = [module.pi_instance_aix_init]

  deployment_type        = "public"
  bastion_host_ip        = module.standard.access_host_or_ip
  squid_server_ip        = local.squid_server_ip
  ansible_host_or_ip     = module.standard.ansible_host_or_ip
  ssh_private_key        = var.ssh_private_key
  configure_ansible_host = false

  src_script_template_name = "aix-init/ansible_exec.sh.tftpl"
  dst_script_file_name     = "aix_nfs_mount.sh"

  src_playbook_template_name = "aix-nfs-mount/playbook-aix-nfs-mount.yml.tftpl"
  dst_playbook_file_name     = "aix-nfs-mount-playbook.yml"
  playbook_template_vars = {
    ORA_NFS_HOST   = local.nfs_server
    ORA_NFS_DEVICE = local.nfs_device
    NFS_MOUNT      = local.nfs_mount
  }

  src_inventory_template_name = "inventory-rac.tftpl"
  dst_inventory_file_name     = "aix-nfs-mount-inventory"
  inventory_template_vars = {
    host_or_ip     = local.aix_primary_ips
    hosts_and_vars = local.hosts_and_vars
  }
}

########################################################
# DNS records for the RAC nodes, node VIPs and SCAN
# Added as a zone to the BIND server running on the
# network services VSI (DNS forwarder of the landing zone)
########################################################

locals {
  rac_nodes_list = [
    for idx in range(var.rac_nodes) : {
      hostname = local.rac_instances[idx].server_name
      mgmt_ip  = local.get_ip_by_network[idx][local.mgmt_network_name]
      pub_ip   = local.get_ip_by_network[idx][local.pub_network_name]
      vip      = cidrhost(var.rac_public_cidr, 245 + idx)
    }
  ]

  dns_playbook_vars = {
    dns_server_ip   = tostring(module.standard.dns_host_or_ip)
    dns_domain_name = tostring(var.cluster_domain)
    scan_name       = tostring(local.scan_name)
    scan_ips        = jsonencode(local.scan_ips_list)
    rac_nodes       = jsonencode(local.rac_nodes_list)
  }
}

module "dns_configuration" {
  source     = "../../../modules/ansible"
  depends_on = [module.pi_instance_aix_init]

  deployment_type        = "public"
  bastion_host_ip        = module.standard.access_host_or_ip
  squid_server_ip        = local.squid_server_ip
  ansible_host_or_ip     = module.standard.ansible_host_or_ip
  ssh_private_key        = var.ssh_private_key
  configure_ansible_host = false

  src_script_template_name = "dns/ansible_exec.sh.tftpl"
  dst_script_file_name     = "dns_configuration.sh"

  src_playbook_template_name = "dns-vsi/playbook-dns-vsi-zone.yml.tftpl"
  dst_playbook_file_name     = "playbook-dns-vsi-zone.yml"
  playbook_template_vars     = local.dns_playbook_vars

  src_inventory_template_name = "inventory-rac.tftpl"
  dst_inventory_file_name     = "dns-inventory"
  inventory_template_vars = {
    host_or_ip = ["localhost"]
  }
}

########################################################
# Download Oracle Binaries from IBM Cloud Object Storage
# to Network Services VSI NFS mount point
########################################################

module "ibmcloud_cos_oracle" {
  source     = "../../../modules/ibmcloud-cos"
  depends_on = [module.standard, terraform_data.reconfigure_ansible_host]

  access_host_or_ip          = module.standard.access_host_or_ip
  target_server_ip           = module.standard.ansible_host_or_ip
  ssh_private_key            = var.ssh_private_key
  ibmcloud_cos_configuration = local.ibmcloud_cos_oracle_configuration
}

module "ibmcloud_cos_patch" {
  source     = "../../../modules/ibmcloud-cos"
  depends_on = [module.ibmcloud_cos_oracle]

  access_host_or_ip          = module.standard.access_host_or_ip
  target_server_ip           = module.standard.ansible_host_or_ip
  ssh_private_key            = var.ssh_private_key
  ibmcloud_cos_configuration = local.ibmcloud_cos_patch_configuration
}

module "ibmcloud_cos_opatch" {
  source     = "../../../modules/ibmcloud-cos"
  depends_on = [module.ibmcloud_cos_patch]

  access_host_or_ip          = module.standard.access_host_or_ip
  target_server_ip           = module.standard.ansible_host_or_ip
  ssh_private_key            = var.ssh_private_key
  ibmcloud_cos_configuration = local.ibmcloud_cos_opatch_configuration
}

module "ibmcloud_cos_grid" {
  source     = "../../../modules/ibmcloud-cos"
  depends_on = [module.ibmcloud_cos_opatch]

  access_host_or_ip          = module.standard.access_host_or_ip
  target_server_ip           = module.standard.ansible_host_or_ip
  ssh_private_key            = var.ssh_private_key
  ibmcloud_cos_configuration = local.ibmcloud_cos_grid_configuration
}

module "ibmcloud_cos_cluvfy" {
  source     = "../../../modules/ibmcloud-cos"
  depends_on = [module.ibmcloud_cos_grid]

  access_host_or_ip          = module.standard.access_host_or_ip
  target_server_ip           = module.standard.ansible_host_or_ip
  ssh_private_key            = var.ssh_private_key
  ibmcloud_cos_configuration = local.ibmcloud_cos_cluvfy_configuration
}

########################################################
# Oracle Grid Infrastructure and RAC Database Installation
########################################################

locals {
  # cluster_nodes string: <node>:<node>-vip,...
  cluster_nodes = join(",", [
    for idx in range(var.rac_nodes) :
    "${local.rac_instances[idx].server_name}:${local.rac_instances[idx].server_name}-vip"
  ])

  oracle_rac_nodes = [
    for idx in range(var.rac_nodes) : {
      name     = local.rac_instances[idx].server_name
      fqdn     = "${local.rac_instances[idx].server_name}.${var.cluster_domain}"
      pub_ip   = local.get_ip_by_network[idx][local.pub_network_name]
      priv1_ip = local.get_ip_by_network[idx][local.priv1_network_name]
      priv2_ip = local.get_ip_by_network[idx][local.priv2_network_name]
      pub_if   = local.aix_network_interfaces.public
      priv1_if = local.aix_network_interfaces.private1
      priv2_if = local.aix_network_interfaces.private2
    }
  ]

  # The RAC collection mounts <nfs_mount>/<file>, so only the file names are passed
  playbook_oracle_install_vars = {
    ORA_NFS_HOST       = local.nfs_server
    ORA_NFS_DEVICE     = local.nfs_device
    DNS_SERVER_IP      = module.standard.dns_host_or_ip
    DATABASE_SW        = var.ibmcloud_cos_configuration.cos_oracle_database_sw_path
    GRID_SW            = var.ibmcloud_cos_configuration.cos_oracle_grid_sw_path
    RU_FILE            = var.ibmcloud_cos_configuration.cos_oracle_ru_file_path
    OPATCH_FILE        = var.ibmcloud_cos_configuration.cos_oracle_opatch_file_path
    CLUVFY_FILE        = var.ibmcloud_cos_configuration.cos_oracle_cluvfy_file_path
    RU_VERSION         = var.ru_version
    ORA_SID            = var.ora_sid
    ROOT_PASSWORD      = var.root_password
    ORA_DB_PASSWORD    = var.ora_db_password
    TIME_ZONE          = var.time_zone
    CLUSTER_DOMAIN     = var.cluster_domain
    CLUSTER_NAME       = var.cluster_name
    CLUSTER_NODES      = local.cluster_nodes
    ORA_VERSION        = local.ora_version
    REDOLOG_SIZE_IN_MB = var.redolog_size_in_mb
    ORAVG_SIZE         = tostring(local.oravg_total_size)
    ORAVG_DISK_COUNT   = tostring(var.pi_oravg_volume.count)
    netmask_pub        = local.netmask_pub
    netmask_pvt        = local.netmask_priv1
    nodes              = jsonencode(local.oracle_rac_nodes)
  }
}

module "oracle_install" {
  source     = "../../../modules/ansible"
  depends_on = [module.ibmcloud_cos_cluvfy, module.pi_instance_aix_nfs_mount, module.dns_configuration]

  deployment_type        = "public"
  bastion_host_ip        = module.standard.access_host_or_ip
  squid_server_ip        = local.squid_server_ip
  ansible_host_or_ip     = module.standard.ansible_host_or_ip
  ssh_private_key        = var.ssh_private_key
  configure_ansible_host = false

  src_script_template_name = "oracle-grid-install-rac/ansible_exec.sh.tftpl"
  dst_script_file_name     = "oracle_install.sh"

  src_playbook_template_name = "oracle-grid-install-rac/playbook-install-oracle-grid.yml.tftpl"
  dst_playbook_file_name     = "playbook-install-oracle-grid.yml"
  playbook_template_vars     = local.playbook_oracle_install_vars

  src_vars_template_name = "oracle-grid-install-rac/rac_vars.yml.tftpl"
  dst_vars_file_name     = "rac_vars.yml"
  vars_template_vars     = local.playbook_oracle_install_vars

  src_inventory_template_name = "inventory-rac.tftpl"
  dst_inventory_file_name     = "oracle-grid-install-inventory"
  inventory_template_vars = {
    host_or_ip     = local.aix_primary_ips
    hosts_and_vars = local.hosts_and_vars
  }
}
