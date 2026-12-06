import { Body, Controller, Get, Headers, HttpCode, HttpStatus, Param, Patch, Post, Query, Res } from '@nestjs/common';
import { isUUID } from 'class-validator';
import type { Response } from 'express';
import { ApiError } from '../common/api-error';
import { AuthUser, CurrentUser, Roles } from '../common/auth-user';
import { RateLimit } from '../common/rate-limit';
import { UuidPipe } from '../common/uuid.pipe';
import { Client, ClientInfo, IpLogService } from '../security/ip-log';
import { CancelOrderDto, ChangeOrderStatusDto, OrdersPageQuery, PlaceOrderDto, SellerOrdersQuery } from './orders.dto';
import { OrdersPage, OrdersService, OrderView } from './orders.service';

const HOUR = 60 * 60_000;

/** The buyer's side: place an order, see own orders, cancel while the shop has not answered. */
@Controller('orders')
export class OrdersController {
  constructor(
    private readonly orders: OrdersService,
    private readonly ipLog: IpLogService,
  ) {}

  /**
   * The app sends an Idempotency-Key (a fresh UUID per checkout) and repeats it if the connection
   * drops: the repeat returns the order already made (200) instead of making a second one (201).
   */
  @Post()
  @RateLimit({ name: 'order', limit: 20, windowMs: HOUR })
  async place(
    @CurrentUser() user: AuthUser,
    @Body() dto: PlaceOrderDto,
    @Client() client: ClientInfo,
    @Res({ passthrough: true }) res: Response,
    @Headers('idempotency-key') key?: string,
  ): Promise<OrderView> {
    if (key !== undefined && !isUUID(key)) {
      throw new ApiError('validation_failed', HttpStatus.BAD_REQUEST, 'Idempotency-Key must be a UUID', { fields: ['Idempotency-Key'] });
    }
    const { order, created } = await this.orders.place(user.id, dto, key);
    // Only a genuinely new order is logged, so a dropped-connection retry does not add a duplicate line.
    if (created) await this.ipLog.record(user.id, 'order', client, `№ ${order.number}`);
    res.status(created ? HttpStatus.CREATED : HttpStatus.OK);
    return order;
  }

  @Get()
  list(@CurrentUser() user: AuthUser, @Query() query: OrdersPageQuery): Promise<OrdersPage> {
    return this.orders.buyerOrders(user.id, query);
  }

  @Get(':id')
  get(@CurrentUser() user: AuthUser, @Param('id', new UuidPipe('Order')) id: string): Promise<OrderView> {
    return this.orders.buyerOrder(user.id, id);
  }

  @Post(':id/cancel')
  @HttpCode(HttpStatus.OK)
  cancel(@CurrentUser() user: AuthUser, @Param('id', new UuidPipe('Order')) id: string, @Body() dto: CancelOrderDto): Promise<OrderView> {
    return this.orders.cancelByBuyer(user.id, id, dto.reason);
  }
}

/** The shop's side: its orders only, found through the signed-in seller, never from the request. */
@Controller('seller/orders')
@Roles('seller')
export class SellerOrdersController {
  constructor(private readonly orders: OrdersService) {}

  /** For the badge: the app asks for it when it opens and every few minutes. Tiny answer. */
  @Get('summary')
  summary(@CurrentUser() user: AuthUser): Promise<Record<'new' | 'confirmed' | 'shipping' | 'active', number>> {
    return this.orders.sellerSummary(user.id);
  }

  @Get()
  list(@CurrentUser() user: AuthUser, @Query() query: SellerOrdersQuery): Promise<OrdersPage> {
    return this.orders.sellerOrders(user.id, query);
  }

  @Get(':id')
  get(@CurrentUser() user: AuthUser, @Param('id', new UuidPipe('Order')) id: string): Promise<OrderView> {
    return this.orders.sellerOrder(user.id, id);
  }

  @Patch(':id')
  change(@CurrentUser() user: AuthUser, @Param('id', new UuidPipe('Order')) id: string, @Body() dto: ChangeOrderStatusDto): Promise<OrderView> {
    return this.orders.changeBySeller(user.id, id, dto);
  }
}
