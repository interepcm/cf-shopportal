# Containers Starter

[![Deploy to Cloudflare](https://deploy.workers.cloudflare.com/button)](https://deploy.workers.cloudflare.com/?url=https://github.com/cloudflare/templates/tree/main/containers-template)

![Containers Template Preview](https://imagedelivery.net/_yJ02hpOMj_EnGvsU2aygw/5aba1fb7-b937-46fd-fa67-138221082200/public)

<!-- dash-content-start -->

This is a [Container](https://developers.cloudflare.com/containers/) starter template.

It demonstrates basic Container coniguration, launching and routing to individual container, load balancing over multiple container, running basic hooks on container status changes.

<!-- dash-content-end -->

Outside of this repo, you can start a new project with this template using [C3](https://developers.cloudflare.com/pages/get-started/c3/) (the `create-cloudflare` CLI):

```bash
npm create cloudflare@latest -- --template=cloudflare/templates/containers-template
```

## Getting Started

First, run:

```bash
npm install
# or
yarn install
# or
pnpm install
# or
bun install
```

Then run the development server (using the package manager of your choice):

```bash
npm run dev
```

Open [http://localhost:8787](http://localhost:8787) with your browser to see the result.

You can start editing your Worker by modifying `src/index.ts` and you can start
editing your Container by editing the content of `container_src`.

## Deploying To Production

| Command          | Action                                |
| :--------------- | :------------------------------------ |
| `npm run deploy` | Deploy your application to Cloudflare |

## Branch Deploys (Prod and Dev)

Use the helper script to deploy branch code from your local source repo into this Worker project:

```bash
./deploy_shopportal_branch.sh <branch-name> prod
```

To keep dev code isolated from prod, deploy to the `dev` target (separate Worker name by default):

```bash
DEV_WORKER_ROUTE=dev.inter-epcm.com/* ./deploy_shopportal_branch.sh <branch-name> dev
```

The `dev` target uses Wrangler environment `dev` by default and deploys containers as `pool-1-dev` (separate from prod `pool-1`).

Default Worker names:
- `prod` target: `cf-shopportal`
- `dev` target: `cf-shopportal-dev`

Override with env vars when needed:
- `WORKER_NAME`, `PROD_WORKER_NAME`, `DEV_WORKER_NAME`
- `WORKER_ROUTE`, `PROD_WORKER_ROUTE`, `DEV_WORKER_ROUTE`
- `WRANGLER_ENV`, `PROD_WRANGLER_ENV`, `DEV_WRANGLER_ENV`
- `DEV_UPSTREAM_HOST` (optional: host used for requests coming from non-production domains like `*.workers.dev`; default: `shop.inter-epcm.com`)

Route precedence is target-specific first:
- `dev` target: `DEV_WORKER_ROUTE` only (`WORKER_ROUTE` is ignored)
- `prod` target: `PROD_WORKER_ROUTE` -> `WORKER_ROUTE`

## Learn More

To learn more about Containers, take a look at the following resources:

- [Container Documentation](https://developers.cloudflare.com/containers/) - learn about Containers
- [Container Class](https://github.com/cloudflare/containers) - learn about the Container helper class

Your feedback and contributions are welcome!
