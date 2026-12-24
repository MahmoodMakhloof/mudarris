import { Global, Module } from '@nestjs/common';
import { ENV, type Env } from '../config/env.module';
import { MemoryObjectStore } from './memory-object-store';
import { OBJECT_STORE } from './object-store';
import { S3ObjectStore } from './s3-object-store';
import { TenantStorage } from './tenant-storage';

@Global()
@Module({
  providers: [
    {
      provide: OBJECT_STORE,
      inject: [ENV],
      useFactory: (env: Env) =>
        env.STORAGE_DRIVER === 's3'
          ? new S3ObjectStore({
              endpoint: env.S3_ENDPOINT,
              publicEndpoint: env.S3_PUBLIC_ENDPOINT,
              region: env.S3_REGION,
              bucket: env.S3_BUCKET!,
              accessKeyId: env.S3_ACCESS_KEY_ID!,
              secretAccessKey: env.S3_SECRET_ACCESS_KEY!,
              forcePathStyle: env.S3_FORCE_PATH_STYLE,
            })
          : new MemoryObjectStore(() => Date.now()),
    },
    TenantStorage,
  ],
  exports: [OBJECT_STORE, TenantStorage],
})
export class StorageModule {}
