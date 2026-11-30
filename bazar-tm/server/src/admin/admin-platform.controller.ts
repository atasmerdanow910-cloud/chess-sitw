import { Body, Controller, Get, Param, Patch } from '@nestjs/common';
import { AuthUser, CurrentUser, Roles } from '../common/auth-user';
import { errors } from '../common/api-error';
import { PlanView, PlatformService, SettingsView, UpdatePlanDto, UpdateSettingsDto } from './platform.service';

/** Owner only: tariffs and the platform's settings (grace and reminder days, trial, founder price). */
@Controller('admin')
@Roles('owner')
export class AdminPlatformController {
  constructor(private readonly platform: PlatformService) {}

  @Get('plans')
  async plans(): Promise<{ items: PlanView[] }> {
    return { items: await this.platform.plans(true) };
  }

  @Patch('plans/:id')
  updatePlan(@CurrentUser() owner: AuthUser, @Param('id') id: string, @Body() dto: UpdatePlanDto): Promise<PlanView> {
    if (!/^[a-z][a-z0-9_]{1,30}$/.test(id)) throw errors.notFound('Plan');
    return this.platform.updatePlan(owner.id, id, dto);
  }

  @Get('settings')
  settings(): Promise<SettingsView> {
    return this.platform.settings();
  }

  @Patch('settings')
  updateSettings(@CurrentUser() owner: AuthUser, @Body() dto: UpdateSettingsDto): Promise<SettingsView> {
    return this.platform.updateSettings(owner.id, dto);
  }
}
