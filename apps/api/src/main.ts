import 'reflect-metadata';
import { NestFactory } from '@nestjs/core';
import { AppModule } from './app.module';
import { applyBodyParsers, applyProxySettings } from './app.setup';
import { loadEnv } from './config/env';

async function bootstrap() {
  const env = loadEnv();
  const app = await NestFactory.create(AppModule);
  applyProxySettings(app, env);
  applyBodyParsers(app);
  app.enableShutdownHooks();
  await app.listen(env.PORT);
}

void bootstrap();
