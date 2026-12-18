########################################################
# Local Variables and Configuration
########################################################

locals {
  # Region mapping for PowerVS zones to VPC regions
  powervs_zone_region_map = {
    "dal10"    = "us-south"
    "dal12"    = "us-south"
    "dal13"    = "us-south"
    "us-south" = "us-south"
    "us-east"  = "us-east"
    "wdc06"    = "us-east"
    "wdc07"    = "us-east"
    "sao01"    = "br-sao"
    "sao04"    = "br-sao"
    "tor01"    = "ca-tor"
    "mon01"    = "ca-tor"
    "eu-de-1"  = "eu-de"
    "eu-de-2"  = "eu-de"
    "lon04"    = "eu-gb"
    "lon06"    = "eu-gb"
    "mad02"    = "eu-es"
    "mad04"    = "eu-es"
    "syd04"    = "au-syd"
    "syd05"    = "au-syd"
    "tok04"    = "jp-tok"
    "osa21"    = "jp-osa"
  }

  # PowerVS zone cloud connection mapping
  powervs_zone_cloud_connection_map = {
    "dal10"    = "us-south"
    "dal12"    = "us-south"
    "dal13"    = "us-south"
    "us-south" = "us-south"
    "us-east"  = "us-east"
    "wdc06"    = "us-east"
    "wdc07"    = "us-east"
    "sao01"    = "br-sao"
    "sao04"    = "br-sao"
    "tor01"    = "ca-tor"
    "mon01"    = "ca-tor"
    "eu-de-1"  = "eu-de"
    "eu-de-2"  = "eu-de"
    "lon04"    = "eu-gb"
    "lon06"    = "eu-gb"
    "mad02"    = "eu-es"
    "mad04"    = "eu-es"
    "syd04"    = "au-syd"
    "syd05"    = "au-syd"
    "tok04"    = "jp-tok"
    "osa21"    = "jp-osa"
  }

  # Derived regions
  powervs_region = lookup(local.powervs_zone_cloud_connection_map, var.powervs_zone, null)
  vpc_region     = lookup(local.powervs_zone_region_map, var.powervs_zone, null)
  vpc_zone       = "${local.vpc_region}-1"

  # NFS mount point for Oracle binaries
  nfs_mount = "/nfs"

  # All networks of this deployment, converted to numeric ranges (start, size) to detect overlapping CIDRs.
  # IPs .241 - .254 of the RAC public network are reserved for SCAN and node VIPs.
  all_cidrs = merge(
    {
      powervs_management = var.powervs_management_network_cidr
      rac_public         = var.rac_public_cidr
      rac_private1       = var.rac_private1_cidr
      rac_private2       = var.rac_private2_cidr
      vpc_vpn            = var.vpc_subnet_cidrs.vpn
      vpc_mgmt           = var.vpc_subnet_cidrs.mgmt
      vpc_vpe            = var.vpc_subnet_cidrs.vpe
      vpc_edge           = var.vpc_subnet_cidrs.edge
    },
    var.client_to_site_vpn.enable ? { vpn_client_pool = var.client_to_site_vpn.client_ip_pool } : {}
  )

  cidr_ranges = {
    for name, cidr in local.all_cidrs : name => {
      start = (
        tonumber(split(".", cidrhost(cidr, 0))[0]) * 16777216 +
        tonumber(split(".", cidrhost(cidr, 0))[1]) * 65536 +
        tonumber(split(".", cidrhost(cidr, 0))[2]) * 256 +
        tonumber(split(".", cidrhost(cidr, 0))[3])
      )
      size = pow(2, 32 - tonumber(split("/", cidr)[1]))
    }
  }

  cidr_names = keys(local.all_cidrs)

  overlapping_cidrs = flatten([
    for i, a in local.cidr_names : [
      for j, b in local.cidr_names :
      "${a} (${local.all_cidrs[a]}) and ${b} (${local.all_cidrs[b]})"
      if i < j &&
      local.cidr_ranges[a].start < local.cidr_ranges[b].start + local.cidr_ranges[b].size &&
      local.cidr_ranges[b].start < local.cidr_ranges[a].start + local.cidr_ranges[a].size
    ]
  ])

  # Oracle version and SCAN name. The SCAN name must match 'scanName' in rac_vars.yml.tftpl
  ora_version = "19c"
  scan_name   = "orac-scan"

  # AIX network interfaces for RAC. Order of attachment: management (en0), public, private1, private2
  aix_network_interfaces = {
    public   = "en1"
    private1 = "en2"
    private2 = "en3"
  }

  # Workspace created by the landing zone
  workspace_guid = module.standard.powervs_workspace_guid

  # Network services configuration for PowerVS instances
  powervs_network_services_config = {
    squid = {
      enable               = true
      squid_server_ip_port = module.standard.proxy_host_or_ip_port
      no_proxy_hosts       = "161.0.0.0/8,${var.vpc_subnet_cidrs.vpn},${var.vpc_subnet_cidrs.mgmt},${var.vpc_subnet_cidrs.vpe},${var.vpc_subnet_cidrs.edge},${var.powervs_management_network_cidr},${var.rac_public_cidr},${var.client_to_site_vpn.client_ip_pool}"
    }
  }

  ########################################################
  # AIX instance configuration
  ########################################################

  # CPU cores with fallback to 0.25 if not specified
  pi_aix_cpu_cores = coalesce(
    try(var.pi_aix_instance.cores, null),
    0.25
  )

  ########################################################
  # Storage configuration
  ########################################################

  pi_boot_volume = {
    name  = "rootvg"
    size  = "40"
    count = "1"
    tier  = "tier1"
  }

  pi_crsdg_volume = {
    name  = "CRSDG"
    size  = "1"
    count = "4"
    tier  = "tier1"
  }

  # Dynamic GIMR sizing based on RAC nodes
  # Formula: 20GB base + (5GB per additional node beyond 2)
  gimr_size_per_disk = var.rac_nodes <= 2 ? "20" : tostring(20 + ((var.rac_nodes - 2) * 5))

  pi_gimr_volume = {
    name  = "GIMR"
    size  = local.gimr_size_per_disk
    count = "2"
    tier  = "tier1"
  }

  pi_arc_volume = {
    name  = "arch"
    size  = "10"
    count = "2"
    tier  = "tier3"
  }

  # --- oravg: node-local, multiple disks per node ---
  expanded_oravg_volumes = flatten([
    for node_idx in range(var.rac_nodes) : [
      for vol_idx in range(tonumber(var.pi_oravg_volume.count)) : {
        node_index = node_idx
        vol_index  = vol_idx
        name       = "${lower(var.pi_oravg_volume.name)}-${vol_idx + 1}"
        size       = var.pi_oravg_volume.size
        tier       = var.pi_oravg_volume.tier
      }
    ]
  ])

  total_oravg_volumes = var.rac_nodes * tonumber(var.pi_oravg_volume.count)

  # --- arch: node-local, non-shared ---
  expanded_arch_volumes = flatten([
    for node_idx in range(var.rac_nodes) : [
      for vol_idx in range(tonumber(local.pi_arc_volume.count)) : {
        node_index = node_idx
        vol_index  = vol_idx
        name       = "${local.pi_arc_volume.name}-${vol_idx + 1}"
        size       = local.pi_arc_volume.size
        tier       = local.pi_arc_volume.tier
      }
    ]
  ])

  total_arch_volumes = var.rac_nodes * tonumber(local.pi_arc_volume.count)

  # --- shared volumes: CRSDG, DATA, REDO, GIMR ---
  expanded_shared_volumes = flatten([
    for vol in [local.pi_crsdg_volume, var.pi_data_volume, var.pi_redo_volume, local.pi_gimr_volume] : [
      for i in range(tonumber(vol.count)) : {
        name = "${lower(vol.name)}-${i + 1}"
        size = vol.size
        tier = vol.tier
      }
    ]
  ])

  shared_count = length(local.expanded_shared_volumes)

  # Total oravg size for Ansible (subtract 1GB for VG overhead)
  oravg_total_size = (tonumber(var.pi_oravg_volume.size) * tonumber(var.pi_oravg_volume.count)) - 1

  ########################################################
  # COS service credentials and download configurations
  # Binaries are downloaded to the File Storage share on the network services VSI
  ########################################################

  cos_service_credentials  = jsondecode(var.ibmcloud_cos_service_credentials)
  cos_apikey               = local.cos_service_credentials.apikey
  cos_resource_instance_id = local.cos_service_credentials.resource_instance_id

  ibmcloud_cos_oracle_configuration = {
    cos_apikey               = local.cos_apikey
    cos_region               = var.ibmcloud_cos_configuration.cos_region
    cos_resource_instance_id = local.cos_resource_instance_id
    cos_bucket_name          = var.ibmcloud_cos_configuration.cos_bucket_name
    cos_dir_name             = var.ibmcloud_cos_configuration.cos_oracle_database_sw_path
    download_dir_path        = local.nfs_mount
  }

  ibmcloud_cos_grid_configuration = {
    cos_apikey               = local.cos_apikey
    cos_region               = var.ibmcloud_cos_configuration.cos_region
    cos_resource_instance_id = local.cos_resource_instance_id
    cos_bucket_name          = var.ibmcloud_cos_configuration.cos_bucket_name
    cos_dir_name             = var.ibmcloud_cos_configuration.cos_oracle_grid_sw_path
    download_dir_path        = local.nfs_mount
  }

  ibmcloud_cos_patch_configuration = {
    cos_apikey               = local.cos_apikey
    cos_region               = var.ibmcloud_cos_configuration.cos_region
    cos_resource_instance_id = local.cos_resource_instance_id
    cos_bucket_name          = var.ibmcloud_cos_configuration.cos_bucket_name
    cos_dir_name             = var.ibmcloud_cos_configuration.cos_oracle_ru_file_path
    download_dir_path        = local.nfs_mount
  }

  ibmcloud_cos_opatch_configuration = {
    cos_apikey               = local.cos_apikey
    cos_region               = var.ibmcloud_cos_configuration.cos_region
    cos_resource_instance_id = local.cos_resource_instance_id
    cos_bucket_name          = var.ibmcloud_cos_configuration.cos_bucket_name
    cos_dir_name             = var.ibmcloud_cos_configuration.cos_oracle_opatch_file_path
    download_dir_path        = local.nfs_mount
  }

  ibmcloud_cos_cluvfy_configuration = {
    cos_apikey               = local.cos_apikey
    cos_region               = var.ibmcloud_cos_configuration.cos_region
    cos_resource_instance_id = local.cos_resource_instance_id
    cos_bucket_name          = var.ibmcloud_cos_configuration.cos_bucket_name
    cos_dir_name             = var.ibmcloud_cos_configuration.cos_oracle_cluvfy_file_path
    download_dir_path        = local.nfs_mount
  }
}
