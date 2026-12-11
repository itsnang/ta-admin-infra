package main

import (
	"bytes"
	"context"
	"encoding/json"
	"fmt"
	"html"
	"io"
	"log"
	"net/http"
	"os"
	"strings"
	"sync"
	"time"

	"github.com/aws/aws-lambda-go/events"
	"github.com/aws/aws-lambda-go/lambda"
	"github.com/aws/aws-sdk-go-v2/aws"
	"github.com/aws/aws-sdk-go-v2/config"
	"github.com/aws/aws-sdk-go-v2/service/ssm"
)

type cloudWatchAlarm struct {
	AlarmName      string `json:"AlarmName"`
	NewStateValue  string `json:"NewStateValue"`
	NewStateReason string `json:"NewStateReason"`
	Region         string `json:"Region"`
}

type telegramPayload struct {
	ChatID                string `json:"chat_id"`
	Text                  string `json:"text"`
	ParseMode             string `json:"parse_mode"`
	DisableWebPagePreview bool   `json:"disable_web_page_preview"`
}

var (
	httpClient = &http.Client{Timeout: 8 * time.Second}
	cfgMu      sync.Mutex
	ssmClient  *ssm.Client
	botToken   string
	chatID     string
)

func getTelegramConfig(ctx context.Context) (string, string, error) {
	cfgMu.Lock()
	defer cfgMu.Unlock()

	if botToken != "" && chatID != "" {
		return botToken, chatID, nil
	}

	if ssmClient == nil {
		awsCfg, err := config.LoadDefaultConfig(ctx)
		if err != nil {
			return "", "", fmt.Errorf("load aws config: %w", err)
		}
		ssmClient = ssm.NewFromConfig(awsCfg)
	}

	env := os.Getenv("ENV")
	if env == "" {
		env = "prod"
	}
	tokenParam := fmt.Sprintf("/ta-admin-infra/%s/TELEGRAM_BOT_TOKEN", env)
	chatParam := fmt.Sprintf("/ta-admin-infra/%s/TELEGRAM_CHAT_ID", env)

	out, err := ssmClient.GetParameters(ctx, &ssm.GetParametersInput{
		Names:          []string{tokenParam, chatParam},
		WithDecryption: aws.Bool(true),
	})
	if err != nil {
		return "", "", fmt.Errorf("fetch telegram SSM params: %w", err)
	}

	values := make(map[string]string, len(out.Parameters))
	for _, p := range out.Parameters {
		if p.Name != nil && p.Value != nil {
			values[*p.Name] = strings.TrimSpace(*p.Value)
		}
	}

	botToken = values[tokenParam]
	chatID = values[chatParam]
	return botToken, chatID, nil
}

func formatMessage(record events.SNSEventRecord) string {
	env := html.EscapeString(strings.ToUpper(os.Getenv("ENV")))
	if env == "" {
		env = "PROD"
	}

	raw := record.SNS.Message
	var alarm cloudWatchAlarm
	if err := json.Unmarshal([]byte(raw), &alarm); err == nil && alarm.AlarmName != "" {
		state := alarm.NewStateValue
		if state == "" {
			state = "UNKNOWN"
		}
		icon := "✅"
		if state == "ALARM" {
			icon = "🚨"
		}
		region := alarm.Region
		if region == "" {
			region = os.Getenv("AWS_REGION")
		}
		reason := alarm.NewStateReason
		if reason == "" {
			reason = "N/A"
		}
		return fmt.Sprintf(
			"%s <b>TA Admin %s — %s</b>\n<b>Alarm:</b> <code>%s</code>\n<b>Region:</b> <code>%s</code>\n<b>Reason:</b> %s",
			icon,
			env,
			html.EscapeString(state),
			html.EscapeString(alarm.AlarmName),
			html.EscapeString(region),
			html.EscapeString(reason),
		)
	}

	subject := record.SNS.Subject
	if subject == "" {
		subject = "AWS Alert"
	}
	if len(raw) > 3000 {
		raw = raw[:3000]
	}
	return fmt.Sprintf("🔔 <b>TA Admin %s — %s</b>\n%s", env, html.EscapeString(subject), html.EscapeString(raw))
}

func handler(ctx context.Context, event events.SNSEvent) error {
	token, chat, err := getTelegramConfig(ctx)
	if err != nil {
		return err
	}
	if token == "" || chat == "" {
		log.Println("Telegram SSM params not configured yet; skipping notification.")
		return nil
	}

	endpoint := fmt.Sprintf("https://api.telegram.org/bot%s/sendMessage", token)
	for _, record := range event.Records {
		body, err := json.Marshal(telegramPayload{
			ChatID:                chat,
			Text:                  formatMessage(record),
			ParseMode:             "HTML",
			DisableWebPagePreview: true,
		})
		if err != nil {
			return fmt.Errorf("marshal telegram payload: %w", err)
		}

		req, err := http.NewRequestWithContext(ctx, http.MethodPost, endpoint, bytes.NewReader(body))
		if err != nil {
			return fmt.Errorf("create telegram request: %w", err)
		}
		req.Header.Set("Content-Type", "application/json")

		res, err := httpClient.Do(req)
		if err != nil {
			return fmt.Errorf("send telegram message: %w", err)
		}
		respBody, _ := io.ReadAll(io.LimitReader(res.Body, 1024))
		res.Body.Close()

		if res.StatusCode >= 300 {
			return fmt.Errorf("telegram API HTTP %d: %s", res.StatusCode, string(respBody))
		}
	}
	return nil
}

func main() {
	lambda.Start(handler)
}
