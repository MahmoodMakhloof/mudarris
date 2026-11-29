import { Module } from '@nestjs/common';
import { AccessCodesModule } from '../access-codes/access-codes.module';
import { StudentsController } from './students.controller';
import { StudentsService } from './students.service';

@Module({ imports: [AccessCodesModule], controllers: [StudentsController], providers: [StudentsService] })
export class StudentsModule {}
