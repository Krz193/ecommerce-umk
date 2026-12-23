<?php

namespace App\Http\Controllers;

use Illuminate\Contracts\View\View;
use Illuminate\Http\Request;
use Illuminate\Support\Facades\DB;
use Illuminate\Support\Str;

class PublicDonationLinkController extends Controller
{
    public function show(Request $request): View
    {
        $rawStoreId = $request->query('storeId');
        $rawContentId = $request->query('contentId');

        $storeId = is_string($rawStoreId) && Str::isUuid($rawStoreId) ? $rawStoreId : null;
        $contentId = is_string($rawContentId) && Str::isUuid($rawContentId) ? $rawContentId : null;

        $store = null;
        $content = null;

        if ($storeId !== null) {
            $store = DB::connection('marketplace')
                ->table('stores')
                ->select(['id', 'name', 'description', 'logo_url', 'city', 'province'])
                ->where('id', $storeId)
                ->first();
        }

        if ($contentId !== null) {
            $contentQuery = DB::connection('marketplace')
                ->table('store_contents')
                ->select(['id', 'title'])
                ->where('id', $contentId);

            if ($storeId !== null) {
                $contentQuery->where('store_id', $storeId);
            }

            $content = $contentQuery->first();
        }

        $params = array_filter([
            'storeId' => $store?->id ?? $storeId,
            'contentId' => $content?->id ?? $contentId,
        ], fn (?string $value) => $value !== null && $value !== '');

        $queryString = http_build_query($params);
        $suffix = $queryString !== '' ? '?'.$queryString : '';

        $appSchemeUrl = "umk://donations/pay{$suffix}";
        $androidIntentUrl = "intent://donations/pay{$suffix}#Intent;scheme=umk;package=com.ecommerceumk.app;end";

        return view('public.donate', [
            'store' => $store,
            'content' => $content,
            'appSchemeUrl' => $appSchemeUrl,
            'androidIntentUrl' => $androidIntentUrl,
        ]);
    }
}
