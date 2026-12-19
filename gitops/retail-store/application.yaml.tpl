apiVersion: argoproj.io/v1alpha1
kind: Application
metadata:
  name: retail-store
  namespace: argocd
  finalizers:
    - resources-finalizer.argocd.argoproj.io
spec:
  project: retail-store

  source:
    repoURL: "https://github.com/${GITHUB_REPOSITORY}.git"
    targetRevision: "${GITHUB_REF_NAME}"
    path: src/app/chart
    helm:
      releaseName: retail-store
      valueFiles:
        - values-stateful.yaml
        - values-lab.yaml
        - values-release.yaml

      parameters:
        - name: cart.image.repository
          value: "${AWS_ECR_REGISTRY}/${AWS_ECR_REPOSITORY_PREFIX}-cart"
          forceString: true

        - name: catalog.image.repository
          value: "${AWS_ECR_REGISTRY}/${AWS_ECR_REPOSITORY_PREFIX}-catalog"
          forceString: true

        - name: checkout.image.repository
          value: "${AWS_ECR_REGISTRY}/${AWS_ECR_REPOSITORY_PREFIX}-checkout"
          forceString: true

        - name: orders.image.repository
          value: "${AWS_ECR_REGISTRY}/${AWS_ECR_REPOSITORY_PREFIX}-orders"
          forceString: true

        - name: ui.image.repository
          value: "${AWS_ECR_REGISTRY}/${AWS_ECR_REPOSITORY_PREFIX}-ui"
          forceString: true

        - name: ui.ingress.hosts[0]
          value: "${APP_DOMAIN}"
          forceString: true

        - name: 'ui.ingress.annotations.alb\.ingress\.kubernetes\.io/certificate-arn'
          value: "${ACM_CERTIFICATE_ARN}"
          forceString: true

  destination:
    server: https://kubernetes.default.svc
    namespace: retail-store

  syncPolicy:
    automated:
      prune: true
      selfHeal: true
      allowEmpty: false

    syncOptions:
      - CreateNamespace=false
