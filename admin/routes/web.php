<?php

use App\Http\Controllers\Admin\AuditLogController;
use App\Http\Controllers\Admin\CategoryController;
use App\Http\Controllers\Admin\DashboardController;
use App\Http\Controllers\Admin\NotificationBroadcastController;
use App\Http\Controllers\Admin\OrderLookupController;
use App\Http\Controllers\Admin\ProductModerationController;
use App\Http\Controllers\Admin\RefundCaseController;
use App\Http\Controllers\Admin\ReportController;
use App\Http\Controllers\Admin\SaleEventController;
use App\Http\Controllers\Admin\StoreModerationController;
use App\Http\Controllers\Admin\UserLookupController;
use App\Http\Controllers\Admin\ProductRecommendationController;
use App\Http\Controllers\Admin\RoleController;
use App\Http\Controllers\Admin\StoreContentController;
use App\Http\Controllers\Admin\SystemFeedbackController;
use App\Http\Controllers\PublicDonationLinkController;

Route::redirect('/', '/login')->name('home');
Route::get('/donate', [PublicDonationLinkController::class, 'show'])->name('public.donate');
Route::get('/.well-known/assetlinks.json', [PublicDonationLinkController::class, 'assetLinks'])->name('public.assetlinks');


Route::middleware(['auth', 'admin'])->group(function () {
    Route::get('dashboard', DashboardController::class)->name('dashboard');

    // UMK Content & Engagement Monitoring (Read-Only + Delete Moderation)
    Route::get('store-contents', [StoreContentController::class, 'index'])->name('admin.store-contents.index');
    Route::delete('store-contents/{storeContent}', [StoreContentController::class, 'destroy'])->whereUuid('storeContent')->name('admin.store-contents.destroy');

    // Product Recommendations
    Route::get('recommendations', [ProductRecommendationController::class, 'index'])->name('admin.recommendations.index');
    Route::post('recommendations', [ProductRecommendationController::class, 'store'])->name('admin.recommendations.store');
    Route::patch('recommendations/{recommendation}', [ProductRecommendationController::class, 'update'])->whereUuid('recommendation')->name('admin.recommendations.update');
    Route::delete('recommendations/{recommendation}', [ProductRecommendationController::class, 'destroy'])->whereUuid('recommendation')->name('admin.recommendations.destroy');

    // Flash Sale & Sale Events CRUD
    Route::get('sale-events', [SaleEventController::class, 'index'])->name('admin.sale-events.index');
    Route::post('sale-events', [SaleEventController::class, 'store'])->name('admin.sale-events.store');
    Route::get('sale-events/{saleEvent}', [SaleEventController::class, 'show'])->whereUuid('saleEvent')->name('admin.sale-events.show');
    Route::patch('sale-events/{saleEvent}', [SaleEventController::class, 'update'])->whereUuid('saleEvent')->name('admin.sale-events.update');
    Route::delete('sale-events/{saleEvent}', [SaleEventController::class, 'destroy'])->whereUuid('saleEvent')->name('admin.sale-events.destroy');
    Route::post('sale-events/{saleEvent}/items', [SaleEventController::class, 'addItem'])->whereUuid('saleEvent')->name('admin.sale-events.items.store');
    Route::patch('sale-events/{saleEvent}/items/{item}', [SaleEventController::class, 'updateItem'])->whereUuid(['saleEvent', 'item'])->name('admin.sale-events.items.update');
    Route::delete('sale-events/{saleEvent}/items/{item}', [SaleEventController::class, 'removeItem'])->whereUuid(['saleEvent', 'item'])->name('admin.sale-events.items.destroy');

    // Broadcast & In-App Notifications
    Route::get('notifications', [NotificationBroadcastController::class, 'index'])->name('admin.notifications.index');
    Route::post('notifications', [NotificationBroadcastController::class, 'store'])->name('admin.notifications.store');
    Route::delete('notifications/{notification}', [NotificationBroadcastController::class, 'destroy'])->whereUuid('notification')->name('admin.notifications.destroy');

    // Dynamic Roles & Permissions (RBAC)
    Route::get('roles', [RoleController::class, 'index'])->name('admin.roles.index');
    Route::post('roles', [RoleController::class, 'store'])->name('admin.roles.store');
    Route::patch('roles/{role}', [RoleController::class, 'update'])->whereUuid('role')->name('admin.roles.update');
    Route::delete('roles/{role}', [RoleController::class, 'destroy'])->whereUuid('role')->name('admin.roles.destroy');
    Route::post('users/{user}/roles', [RoleController::class, 'assignUserRole'])->whereUuid('user')->name('admin.users.roles.assign');


    // Categories CRUD
    Route::get('categories', [CategoryController::class, 'index'])->name('admin.categories.index');
    Route::post('categories', [CategoryController::class, 'store'])->name('admin.categories.store');
    Route::patch('categories/{category}', [CategoryController::class, 'update'])->whereUuid('category')->name('admin.categories.update');
    Route::delete('categories/{category}', [CategoryController::class, 'destroy'])->whereUuid('category')->name('admin.categories.destroy');

    // Stores Moderation & CRUD
    Route::get('stores', [StoreModerationController::class, 'index'])->name('admin.stores.index');
    Route::post('stores', [StoreModerationController::class, 'store'])->name('admin.stores.store');
    Route::get('stores/{store}', [StoreModerationController::class, 'show'])->whereUuid('store')->name('admin.stores.show');
    Route::patch('stores/{store}', [StoreModerationController::class, 'update'])->whereUuid('store')->name('admin.stores.update');
    Route::delete('stores/{store}', [StoreModerationController::class, 'destroy'])->whereUuid('store')->name('admin.stores.destroy');
    Route::patch('stores/{store}/approve', [StoreModerationController::class, 'approve'])->whereUuid('store')->name('admin.stores.approve');
    Route::patch('stores/{store}/suspend', [StoreModerationController::class, 'suspend'])->whereUuid('store')->name('admin.stores.suspend');
    Route::post('stores/{store}/assistants', [StoreModerationController::class, 'assignAssistant'])->whereUuid('store')->name('admin.stores.assistants.assign');
    Route::delete('stores/{store}/assistants/{user}', [StoreModerationController::class, 'removeAssistant'])->whereUuid(['store', 'user'])->name('admin.stores.assistants.remove');

    // Products Moderation & CRUD
    Route::get('products', [ProductModerationController::class, 'index'])->name('admin.products.index');
    Route::post('products', [ProductModerationController::class, 'store'])->name('admin.products.store');
    Route::get('products/{product}', [ProductModerationController::class, 'show'])->whereUuid('product')->name('admin.products.show');
    Route::patch('products/{product}', [ProductModerationController::class, 'update'])->whereUuid('product')->name('admin.products.update');
    Route::delete('products/{product}', [ProductModerationController::class, 'destroy'])->whereUuid('product')->name('admin.products.destroy');
    Route::patch('products/{product}/archive', [ProductModerationController::class, 'archive'])->whereUuid('product')->name('admin.products.archive');
    Route::patch('products/{product}/restore', [ProductModerationController::class, 'restore'])->whereUuid('product')->name('admin.products.restore');

    Route::get('orders', [OrderLookupController::class, 'index'])->name('admin.orders.index');
    Route::get('orders/{order}', [OrderLookupController::class, 'show'])->whereUuid('order')->name('admin.orders.show');

    Route::get('users', [UserLookupController::class, 'index'])->name('admin.users.index');
    Route::post('users', [UserLookupController::class, 'store'])->name('admin.users.store');
    Route::get('users/{user}', [UserLookupController::class, 'show'])->whereUuid('user')->name('admin.users.show');
    Route::patch('users/{user}', [UserLookupController::class, 'update'])->whereUuid('user')->name('admin.users.update');
    Route::delete('users/{user}', [UserLookupController::class, 'destroy'])->whereUuid('user')->name('admin.users.destroy');


    Route::get('refund-cases', [RefundCaseController::class, 'index'])->name('admin.refund-cases.index');
    Route::get('refund-cases/create', [RefundCaseController::class, 'create'])->name('admin.refund-cases.create');
    Route::post('refund-cases', [RefundCaseController::class, 'store'])->name('admin.refund-cases.store');
    Route::get('refund-cases/{refundCase}', [RefundCaseController::class, 'show'])->name('admin.refund-cases.show');
    Route::patch('refund-cases/{refundCase}', [RefundCaseController::class, 'update'])->name('admin.refund-cases.update');

    // System Feedback & Helpdesk (Excel B13 & B33)
    Route::get('system-feedbacks', [SystemFeedbackController::class, 'index'])->name('admin.system-feedbacks.index');
    Route::patch('system-feedbacks/{systemFeedback}', [SystemFeedbackController::class, 'update'])->whereUuid('systemFeedback')->name('admin.system-feedbacks.update');
    Route::delete('system-feedbacks/{systemFeedback}', [SystemFeedbackController::class, 'destroy'])->whereUuid('systemFeedback')->name('admin.system-feedbacks.destroy');

    // Trainings & Pelatihan UMK (Excel A8 & A9)
    Route::get('trainings', [App\Http\Controllers\Admin\TrainingController::class, 'index'])->name('admin.trainings.index');
    Route::post('trainings', [App\Http\Controllers\Admin\TrainingController::class, 'store'])->name('admin.trainings.store');
    Route::patch('trainings/{training}', [App\Http\Controllers\Admin\TrainingController::class, 'update'])->whereUuid('training')->name('admin.trainings.update');
    Route::delete('trainings/{training}', [App\Http\Controllers\Admin\TrainingController::class, 'destroy'])->whereUuid('training')->name('admin.trainings.destroy');
    Route::post('trainings/{training}/participants', [App\Http\Controllers\Admin\TrainingController::class, 'addParticipant'])->whereUuid('training')->name('admin.trainings.participants.add');
    Route::patch('trainings/{training}/participants/{participant}', [App\Http\Controllers\Admin\TrainingController::class, 'updateParticipant'])->whereUuid(['training', 'participant'])->name('admin.trainings.participants.update');
    Route::delete('trainings/{training}/participants/{participant}', [App\Http\Controllers\Admin\TrainingController::class, 'removeParticipant'])->whereUuid(['training', 'participant'])->name('admin.trainings.participants.remove');

    // Donasi UMK (Excel A11 & A20)
    Route::get('donations', [App\Http\Controllers\Admin\DonationController::class, 'index'])->name('admin.donations.index');
    Route::post('donations/stores/{store}/disbursements', [App\Http\Controllers\Admin\DonationController::class, 'storeDisbursement'])->whereUuid('store')->name('admin.donations.disbursements.store');
    Route::patch('donations/{donation}', [App\Http\Controllers\Admin\DonationController::class, 'update'])->whereUuid('donation')->name('admin.donations.update');
    Route::delete('donations/{donation}', [App\Http\Controllers\Admin\DonationController::class, 'destroy'])->whereUuid('donation')->name('admin.donations.destroy');

    Route::get('reports', [ReportController::class, 'index'])->name('admin.reports.index');
    Route::get('audit-logs', [AuditLogController::class, 'index'])->name('admin.audit-logs.index');
});

require __DIR__.'/settings.php';

