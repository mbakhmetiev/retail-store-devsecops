apiVersion: eksctl.io/v1alpha5
kind: ClusterConfig

metadata:
  name: ${EKS_CLUSTER_NAME}
  region: ${AWS_REGION}
  version: "${EKS_KUBERNETES_VERSION}"
  tags:
    Project: ${PROJECT_NAME}
    Environment: ${ENVIRONMENT}
    Lifecycle: disposable
    ManagedBy: eksctl

autoModeConfig:
  enabled: false

availabilityZones:
  - ${EKS_AVAILABILITY_ZONE_1}
  - ${EKS_AVAILABILITY_ZONE_2}

vpc:
  cidr: ${EKS_VPC_CIDR}
  nat:
    gateway: ${EKS_NAT_GATEWAY}
  clusterEndpoints:
    publicAccess: true
    privateAccess: true

accessConfig:
  authenticationMode: API

iam:
  withOIDC: true

managedNodeGroups:
  - name: ${EKS_NODEGROUP_NAME}
    instanceType: ${EKS_NODE_INSTANCE_TYPE}
    desiredCapacity: ${EKS_NODE_DESIRED_CAPACITY}
    minSize: ${EKS_NODE_MIN_SIZE}
    maxSize: ${EKS_NODE_MAX_SIZE}
    privateNetworking: true
    volumeSize: ${EKS_NODE_VOLUME_SIZE}
    volumeType: ${EKS_NODE_VOLUME_TYPE}
    volumeEncrypted: true
    amiFamily: ${EKS_NODE_AMI_FAMILY}
    disableIMDSv1: true
    disablePodIMDS: true
