import 'reflect-metadata';
import { NestFactory } from '@nestjs/core';
import { WsAdapter } from '@nestjs/platform-ws';
import { AppModule } from './app.module';
import { applyBodyParsers, applyHttpDefaults, applyProxySettings } from './app.setup';
import { loadEnv } from './config/env';

async function bootstrap() {
  const env = loadEnv();
  const app = await NestFactory.create(AppModule);
  app.useWebSocketAdapter(new WsAdapter(app));
  applyHttpDefaults(app);
  applyProxySettings(app, env);
  applyBodyParsers(app);
  app.enableShutdownHooks();
  await app.listen(env.PORT);
}

void bootstrap();
